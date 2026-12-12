# frozen_string_literal: true

RSpec.describe 'Manager integration with real fixtures' do
  include FixtureHelpers

  let(:ar) { ActiveRecord::Base }
  let(:connection) { double('Connection') } # rubocop:disable RSpec/VerifiedDoubles
  let(:logger) { instance_double(PgObjects::Logger, write: nil, debug: nil) }
  let(:config) { PgObjects::Config.config }
  let(:integration_path) { File.join(fixtures_root_path, 'integration') }
  let(:executed) { [] }
  let(:extensions) { ['sql'] }

  subject(:manager) do
    PgObjects::Manager.new(db_object_factory: PgObjects::DbObjectFactory.new, config:, logger:)
  end

  before do
    FileUtils.rm_rf(integration_path) # isolate each example's fixture set

    allow(ar).to receive(:connection) { connection }
    allow(connection).to receive(:adapter_name).and_return('PostgreSQL')
    allow(connection).to receive(:execute) { |sql| executed << sql }
    allow(connection).to receive(:transaction).and_yield

    allow(config).to receive_messages(before_path: integration_path, extensions:, silent: true)
  end

  context 'with a simple dependency (a depends_on b)' do
    it 'executes the dependency before the dependent' do
      sql_b = create_object_fixture('b')
      sql_a = create_object_fixture('a', deps: ['b'])

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_b, sql_a])
    end
  end

  context 'with a linear chain a -> b -> c -> d' do
    it 'executes objects in linear dependency order' do
      sql_d = create_object_fixture('d')
      sql_c = create_object_fixture('c', deps: ['d'])
      sql_b = create_object_fixture('b', deps: ['c'])
      sql_a = create_object_fixture('a', deps: ['b'])

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_d, sql_c, sql_b, sql_a])
    end
  end

  context 'with same-named objects in different schemas' do
    let(:sql_app) { "CREATE FUNCTION app.thing() RETURNS integer AS $$ SELECT 1; $$ LANGUAGE sql;\n" }
    let(:sql_audit) { "CREATE FUNCTION audit.thing() RETURNS integer AS $$ SELECT 1; $$ LANGUAGE sql;\n" }
    let(:sql_consumer) do
      "--!depends_on app.thing\nCREATE FUNCTION consumer() RETURNS integer AS $$ SELECT 1; $$ LANGUAGE sql;\n"
    end

    before do
      # Consumer loads first (alphabetical glob) so the schema-qualified
      # directive — not file order — must drive resolution of app.thing.
      create_file_with('integration', '1_consumer.sql', sql_consumer)
      create_file_with('integration', '2_app_thing.sql', sql_app)
      create_file_with('integration', '3_audit_thing.sql', sql_audit)
    end

    it 'resolves the schema-qualified dependency unambiguously and in order' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_app, sql_consumer, sql_audit])
    end
  end

  context 'with a diamond graph (a -> b, a -> c, b -> d, c -> d)' do
    it 'executes the shared dependency once, before its dependents' do
      sql_d = create_object_fixture('d')
      sql_b = create_object_fixture('b', deps: ['d'])
      sql_c = create_object_fixture('c', deps: ['d'])
      sql_a = create_object_fixture('a', deps: %w[b c])

      manager.load_files(:before).create_objects

      # d resolved once and first; a last; b/c follow a's declared dependency order
      expect(executed).to eq([sql_d, sql_b, sql_c, sql_a])
    end
  end

  context 'with a deep dependency chain built via the chain helper' do
    it 'executes a four-level chain in dependency order' do
      sql_a, sql_b, sql_c, sql_d = create_dependency_chain(%w[a b c d])

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_d, sql_c, sql_b, sql_a])
    end
  end

  context 'with comma-separated dependencies on a single directive line' do
    it 'resolves every dependency listed on one line' do
      sql_b = create_object_fixture('b')
      sql_c = create_object_fixture('c')
      sql_a = create_object_fixture('a', deps: %w[b c], single_line_deps: true)

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_b, sql_c, sql_a])
    end
  end

  context 'with a schema-qualified dependency' do
    it 'resolves a dependency that is referenced by its schema-qualified name' do
      sql_dep = create_object_fixture('thing', schema: 'app')
      sql_consumer = create_object_fixture('consumer', deps: ['app.thing'])

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_dep, sql_consumer])
    end
  end

  context 'with a dependency cycle (a -> b -> c -> a)' do
    before do
      create_object_fixture('a', deps: ['b'])
      create_object_fixture('b', deps: ['c'])
      create_object_fixture('c', deps: ['a'])
    end

    it 'raises CyclicDependencyError with the full cycle chain in the message' do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::CyclicDependencyError, 'a -> b -> c -> a')
    end

    it 'exposes the cycle path on the error', :aggregate_failures do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::CyclicDependencyError) { |error| expect(error.cycle_path).to eq(%w[a b c a]) }
    end
  end

  context 'with an ambiguous dependency (same-named files in different folders)' do
    before do
      create_object_fixture('thing', sub_path: 'integration/sub1')
      create_object_fixture('thing', sub_path: 'integration/sub2')
      create_object_fixture('consumer', deps: ['thing'])
    end

    it 'raises AmbiguousDependencyError listing every candidate file in the message', :aggregate_failures do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::AmbiguousDependencyError) { |error|
          expect(error.message).to include('thing', 'sub1/thing.sql', 'sub2/thing.sql', 'consumer.sql')
        }
    end

    it 'exposes the candidate paths and the referrer on the error', :aggregate_failures do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::AmbiguousDependencyError) { |error|
          expect(error.candidates).to contain_exactly(
            a_string_ending_with('sub1/thing.sql'),
            a_string_ending_with('sub2/thing.sql')
          )
          expect(error.referrer).to end_with('consumer.sql')
        }
    end
  end

  context 'with a dependency that matches no loaded object' do
    before { create_object_fixture('consumer', deps: ['missing_thing']) }

    it 'raises DependencyNotExistError naming the referrer file in the message', :aggregate_failures do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::DependencyNotExistError) { |error|
          expect(error.message).to include('missing_thing', 'consumer.sql')
          expect(error.referrer).to end_with('consumer.sql')
        }
    end
  end

  context 'with a self-referential dependency' do
    before { create_object_fixture('a', deps: ['a']) }

    it 'raises CyclicDependencyError with the object repeated in the chain' do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::CyclicDependencyError, 'a -> a')
    end
  end

  context 'with a cycle entered from a non-cycle object (x -> a -> b -> a)' do
    before do
      create_object_fixture('x', deps: ['a'])
      create_object_fixture('a', deps: ['b'])
      create_object_fixture('b', deps: ['a'])
    end

    it 'reports only the cycle members, not the entry path' do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::CyclicDependencyError, 'a -> b -> a')
    end
  end

  context 'with auto-detected dependencies of a view on a view' do
    let(:sql_top) { "CREATE VIEW app.top_orders AS SELECT * FROM app.big_orders WHERE total > 1000;\n" }
    let(:sql_big) { "CREATE VIEW app.big_orders AS SELECT * FROM app.orders WHERE total > 100;\n" }
    let(:sql_orders) { "CREATE TABLE app.orders (id integer, total numeric);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      # Files load in reverse dependency order, so only the detected
      # references can put the table and the inner view first.
      create_file_with('integration', '1_top_orders.sql', sql_top)
      create_file_with('integration', '2_big_orders.sql', sql_big)
      create_file_with('integration', '3_orders.sql', sql_orders)
    end

    it 'creates the table, then the inner view, then the outer view' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_orders, sql_big, sql_top])
    end
  end

  context 'with auto-detected dependencies of a trigger on its function' do
    let(:sql_trigger) do
      "CREATE TRIGGER audit_accounts AFTER UPDATE ON accounts FOR EACH ROW EXECUTE FUNCTION audit_fn();\n"
    end
    let(:sql_function) do
      "CREATE FUNCTION audit_fn() RETURNS trigger AS $$ BEGIN RETURN NEW; END $$ LANGUAGE plpgsql;\n"
    end
    let(:sql_accounts) { "CREATE TABLE accounts (id integer, balance numeric);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_audit_accounts.sql', sql_trigger)
      create_file_with('integration', '2_audit_fn.sql', sql_function)
      create_file_with('integration', '3_accounts.sql', sql_accounts)
    end

    it 'creates the table and the trigger function before the trigger' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_accounts, sql_function, sql_trigger])
    end
  end

  context 'with two mutually calling PL/pgSQL functions' do
    let(:auto_detect) { true }
    let(:sql_ping) do
      "CREATE FUNCTION ping(n int) RETURNS int AS $$ BEGIN RETURN pong(n - 1); END $$ LANGUAGE plpgsql;\n"
    end
    let(:sql_pong) do
      "CREATE FUNCTION pong(n int) RETURNS int AS $$ BEGIN RETURN ping(n - 1); END $$ LANGUAGE plpgsql;\n"
    end

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(auto_detect)

      create_file_with('integration', 'ping.sql', sql_ping)
      create_file_with('integration', 'pong.sql', sql_pong)
    end

    it 'creates both in file order without a cycle when detection is on' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_ping, sql_pong])
    end

    context 'when detection is off' do
      let(:auto_detect) { false }

      it 'creates both in file order' do
        manager.load_files(:before).create_objects

        expect(executed).to eq([sql_ping, sql_pong])
      end
    end
  end

  context 'with a PL/pgSQL trigger function reading a view in its body' do
    let(:auto_detect) { true }
    let(:sql_trigger) do
      "CREATE TRIGGER audit_accounts AFTER UPDATE ON accounts FOR EACH ROW EXECUTE FUNCTION audit_fn();\n"
    end
    let(:sql_function) do
      'CREATE FUNCTION audit_fn() RETURNS trigger AS $$ BEGIN PERFORM * FROM balances; RETURN NEW; END $$ ' \
        "LANGUAGE plpgsql;\n"
    end
    let(:sql_view) { "CREATE VIEW balances AS SELECT id, balance FROM accounts;\n" }
    let(:sql_accounts) { "CREATE TABLE accounts (id integer, balance numeric);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(auto_detect)

      create_file_with('integration', '1_audit_accounts.sql', sql_trigger)
      create_file_with('integration', '2_audit_fn.sql', sql_function)
      create_file_with('integration', '3_balances.sql', sql_view)
      create_file_with('integration', '4_accounts.sql', sql_accounts)
    end

    it 'creates the function before the trigger but not after the view when detection is on' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_accounts, sql_function, sql_trigger, sql_view])
    end

    context 'when detection is off' do
      let(:auto_detect) { false }

      it 'creates the objects in file order' do
        manager.load_files(:before).create_objects

        expect(executed).to eq([sql_trigger, sql_function, sql_view, sql_accounts])
      end
    end
  end

  context 'with two mutually calling SQL-language functions' do
    let(:auto_detect) { true }
    let(:sql_ping) { "CREATE FUNCTION ping(n int) RETURNS int AS $$ SELECT pong(n - 1) $$ LANGUAGE sql;\n" }
    let(:sql_pong) { "CREATE FUNCTION pong(n int) RETURNS int LANGUAGE sql RETURN ping(n - 1);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(auto_detect)

      create_file_with('integration', 'ping.sql', sql_ping)
      create_file_with('integration', 'pong.sql', sql_pong)
    end

    it 'raises CyclicDependencyError when detection is on' do
      expect { manager.load_files(:before).create_objects }
        .to raise_error(PgObjects::CyclicDependencyError, 'ping -> pong -> ping')
    end

    context 'when detection is off' do
      let(:auto_detect) { false }

      it 'creates both in file order' do
        manager.load_files(:before).create_objects

        expect(executed).to eq([sql_ping, sql_pong])
      end
    end
  end

  context 'with two mutually calling polymorphic SQL-language functions' do
    let(:sql_ping) { "CREATE FUNCTION ping(v anyelement) RETURNS anyelement AS $$ SELECT pong(v) $$ LANGUAGE sql;\n" }
    let(:sql_pong) { "CREATE FUNCTION pong(v anyelement) RETURNS anyelement AS $$ SELECT ping(v) $$ LANGUAGE sql;\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', 'ping.sql', sql_ping)
      create_file_with('integration', 'pong.sql', sql_pong)
    end

    it 'creates both in file order, as their string bodies are not checked against existing objects' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_ping, sql_pong])
    end
  end

  context 'with SQL-language function bodies calling other functions' do
    let(:sql_report) do
      "CREATE FUNCTION report() RETURNS bigint AS $$ SELECT total(3) + atomic_total() $$ LANGUAGE sql;\n"
    end
    let(:sql_total) do
      'CREATE FUNCTION total(n int) RETURNS bigint AS $$ SELECT CASE WHEN n > 0 THEN total(n - 1) ELSE 0 END $$ ' \
        "LANGUAGE sql;\n"
    end
    let(:sql_atomic) do
      "CREATE FUNCTION atomic_total() RETURNS bigint LANGUAGE sql BEGIN ATOMIC SELECT count(*) FROM ledger; END;\n"
    end
    let(:sql_ledger) { "CREATE TABLE ledger (id integer);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      # The recursive call of total resolves to total itself and is dropped.
      create_file_with('integration', '1_report.sql', sql_report)
      create_file_with('integration', '2_total.sql', sql_total)
      create_file_with('integration', '3_atomic_total.sql', sql_atomic)
      create_file_with('integration', '4_ledger.sql', sql_ledger)
    end

    it 'creates every function and relation of a body before the function' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_total, sql_ledger, sql_atomic, sql_report])
    end
  end

  context 'with auto-detected type dependencies (domain -> type -> table chain)' do
    let(:sql_report) do
      "CREATE FUNCTION app.open_orders() RETURNS SETOF app.orders AS $$ SELECT 1 $$ LANGUAGE sql;\n"
    end
    let(:sql_orders) do
      "CREATE TABLE app.orders (id integer, price app.price, tags text[], created_at timestamptz);\n"
    end
    let(:sql_price) { "CREATE DOMAIN app.price AS app.money_amount CHECK (app.is_positive(VALUE));\n" }
    let(:sql_money) { "CREATE TYPE app.money_amount AS (amount numeric, currency app.currency);\n" }
    let(:sql_currency) { "CREATE TYPE app.currency AS ENUM ('EUR', 'USD');\n" }
    let(:sql_positive) do
      "CREATE FUNCTION app.is_positive(v app.money_amount) RETURNS boolean AS $$ SELECT true $$ LANGUAGE sql;\n"
    end

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      # Files load in reverse dependency order, so only the detected type
      # references can order them; built-in types resolve to nothing.
      create_file_with('integration', '1_open_orders.sql', sql_report)
      create_file_with('integration', '2_orders.sql', sql_orders)
      create_file_with('integration', '3_price.sql', sql_price)
      create_file_with('integration', '4_is_positive.sql', sql_positive)
      create_file_with('integration', '5_money_amount.sql', sql_money)
      create_file_with('integration', '6_currency.sql', sql_currency)
    end

    it 'creates every type before the objects using it' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_currency, sql_money, sql_positive, sql_price, sql_orders, sql_report])
    end
  end

  context 'with an operator class on a custom operator' do
    let(:sql_ops) do
      "CREATE OPERATOR CLASS pair_ops DEFAULT FOR TYPE pair USING btree AS OPERATOR 1 <, FUNCTION 1 pair_cmp(pair, pair);\n"
    end
    let(:sql_lt) { "CREATE OPERATOR < (FUNCTION = pair_lt, LEFTARG = pair, RIGHTARG = pair);\n" }
    let(:sql_lt_fn) { "CREATE FUNCTION pair_lt(a pair, b pair) RETURNS boolean LANGUAGE sql RETURN a.x < b.x;\n" }
    let(:sql_cmp) { "CREATE FUNCTION pair_cmp(a pair, b pair) RETURNS int LANGUAGE sql RETURN a.x - b.x;\n" }
    let(:sql_pair) { "CREATE TYPE pair AS (x int, y int);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_pair_ops.sql', sql_ops)
      create_file_with('integration', '2_pair_lt.sql', sql_lt)
      create_file_with('integration', '3_pair_lt_fn.sql', sql_lt_fn)
      create_file_with('integration', '4_pair_cmp.sql', sql_cmp)
      create_file_with('integration', '5_pair.sql', sql_pair)
    end

    it 'creates the type, the operator with its function and the support function before the class' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_pair, sql_lt_fn, sql_lt, sql_cmp, sql_ops])
    end
  end

  context 'with two operators naming each other as commutators' do
    let(:sql_left) { "CREATE OPERATOR <<< (FUNCTION = lt_fn, LEFTARG = int, RIGHTARG = int, COMMUTATOR = >>>);\n" }
    let(:sql_right) { "CREATE OPERATOR >>> (FUNCTION = gt_fn, LEFTARG = int, RIGHTARG = int, COMMUTATOR = <<<);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', 'left.sql', sql_left)
      create_file_with('integration', 'right.sql', sql_right)
    end

    it 'creates both in file order without a cycle' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_left, sql_right])
    end
  end

  context 'with a policy using a function and a rule writing to another table' do
    let(:sql_policy) { "CREATE POLICY own_rows ON accounts USING (owner = current_owner());\n" }
    let(:sql_rule) do
      "CREATE RULE log_delete AS ON DELETE TO accounts DO ALSO INSERT INTO deletions VALUES (OLD.id);\n"
    end
    let(:sql_owner_fn) { "CREATE FUNCTION current_owner() RETURNS text LANGUAGE sql RETURN current_user;\n" }
    let(:sql_deletions) { "CREATE TABLE deletions (id integer);\n" }
    let(:sql_accounts) { "CREATE TABLE accounts (id integer, owner text);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_own_rows.sql', sql_policy)
      create_file_with('integration', '2_log_delete.sql', sql_rule)
      create_file_with('integration', '3_current_owner.sql', sql_owner_fn)
      create_file_with('integration', '4_deletions.sql', sql_deletions)
      create_file_with('integration', '5_accounts.sql', sql_accounts)
    end

    it 'creates the tables and the function before the policy and the rule' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_accounts, sql_owner_fn, sql_policy, sql_deletions, sql_rule])
    end
  end

  context 'with a multi-statement file' do
    let(:sql_report) { "CREATE VIEW report AS SELECT f(id) FROM v;\n" }
    let(:sql_schema) do
      <<~SQL
        CREATE TABLE t (id integer, parent_id integer);
        CREATE INDEX t_idx ON t (id);
        CREATE FUNCTION f(i integer) RETURNS integer LANGUAGE sql RETURN i;
        CREATE VIEW v AS SELECT f(id) AS id FROM t;
        ALTER TABLE t ADD CONSTRAINT t_parent_fk FOREIGN KEY (parent_id) REFERENCES parents (id);
        GRANT SELECT ON v TO PUBLIC;
      SQL
    end
    let(:sql_parents) { "CREATE TABLE parents (id integer PRIMARY KEY);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      # The report uses objects defined by later statements of the schema
      # file, and only a later statement of the schema file names parents.
      create_file_with('integration', '1_report.sql', sql_report)
      create_file_with('integration', '2_schema.sql', sql_schema)
      create_file_with('integration', '3_parents.sql', sql_parents)
    end

    it 'orders the file by the references of all its statements and resolves its later objects' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_parents, sql_schema, sql_report])
    end

    it 'logs no edge from the file to the objects it defines itself' do
      manager.load_files(:before).create_objects

      expect(logger).not_to have_received(:debug).with(/detected dependency 2_schema -> (t|f|v) /)
    end
  end

  context 'with a detected cycle broken by ignore_dependency' do
    let(:sql_ping) { "CREATE FUNCTION ping(n int) RETURNS int AS $$ SELECT pong(n - 1) $$ LANGUAGE sql;\n" }
    let(:sql_pong) { "--!ignore_dependency ping\nCREATE FUNCTION pong(n int) RETURNS int LANGUAGE sql RETURN ping(n - 1);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', 'ping.sql', sql_ping)
      create_file_with('integration', 'pong.sql', sql_pong)
    end

    it 'keeps only the edge that is not ignored' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_pong, sql_ping])
    end

    it 'logs the ignored edge' do
      manager.load_files(:before).create_objects

      expect(logger).to have_received(:debug).with('ignored detected dependency pong -> ping (ping.sql)')
    end
  end

  context 'with a detected cycle broken by ignoring the public-qualified name of a later statement' do
    let(:sql_schema) do
      "CREATE TABLE t (id int);\nCREATE FUNCTION ping(n int) RETURNS int AS $$ SELECT pong(n - 1) $$ LANGUAGE sql;\n"
    end
    let(:sql_pong) do
      "--!ignore_dependency public.ping\nCREATE FUNCTION pong(n int) RETURNS int LANGUAGE sql RETURN ping(n - 1);\n"
    end

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', 'pong.sql', sql_pong)
      create_file_with('integration', 'schema.sql', sql_schema)
    end

    it 'keeps only the edge that is not ignored' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_pong, sql_schema])
    end
  end

  context 'with a view ignoring the detected dependency it also lists in depends_on' do
    let(:sql_top) do
      "--!ignore_dependency app.big_orders\n--!depends_on 2_big_orders\n" \
        "CREATE VIEW app.top_orders AS SELECT * FROM app.big_orders;\n"
    end
    let(:sql_big) { "CREATE VIEW app.big_orders AS SELECT * FROM app.orders;\n" }
    let(:sql_orders) { "CREATE TABLE app.orders (id integer, total numeric);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_top_orders.sql', sql_top)
      create_file_with('integration', '2_big_orders.sql', sql_big)
      create_file_with('integration', '3_orders.sql', sql_orders)
    end

    it 'still creates the explicit dependency first' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_orders, sql_big, sql_top])
    end
  end

  context 'with a view that turns detection off but keeps an explicit dependency' do
    let(:sql_top) do
      "--!no_auto_dependencies\n--!depends_on 3_orders\nCREATE VIEW app.top_orders AS SELECT * FROM app.big_orders;\n"
    end
    let(:sql_big) { "CREATE VIEW app.big_orders AS SELECT * FROM app.orders;\n" }
    let(:sql_orders) { "CREATE TABLE app.orders (id integer, total numeric);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_top_orders.sql', sql_top)
      create_file_with('integration', '2_big_orders.sql', sql_big)
      create_file_with('integration', '3_orders.sql', sql_orders)
    end

    it 'orders that view by depends_on only and the other files by detection' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_orders, sql_top, sql_big])
    end
  end

  context 'with a base type, its I/O functions and its shell type in separate files' do
    let(:sql_is_empty) { "CREATE FUNCTION b_is_empty(v b) RETURNS boolean AS $$ SELECT false $$ LANGUAGE sql;\n" }
    let(:sql_things) { "CREATE TABLE things (v b);\n" }
    let(:sql_type) { "CREATE TYPE b (INPUT = b_in, OUTPUT = b_out, INTERNALLENGTH = 16);\n" }
    let(:sql_in) { "CREATE FUNCTION b_in(cstring) RETURNS b AS 'b_mod', 'b_in' LANGUAGE C STRICT;\n" }
    let(:sql_out) { "CREATE FUNCTION b_out(b) RETURNS cstring AS 'b_mod', 'b_out' LANGUAGE C STRICT;\n" }
    let(:sql_shell) { "CREATE TYPE b;\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      # The C I/O functions need only the shell type; the SQL function and the
      # table need the full definition, which needs the I/O functions.
      create_file_with('integration', '1_b_is_empty.sql', sql_is_empty)
      create_file_with('integration', '2_things.sql', sql_things)
      create_file_with('integration', '3_b.sql', sql_type)
      create_file_with('integration', '4_b_in.sql', sql_in)
      create_file_with('integration', '5_b_out.sql', sql_out)
      create_file_with('integration', '6_b_shell.sql', sql_shell)
    end

    it 'creates the shell type, the I/O functions, the full type, then its users' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_shell, sql_in, sql_out, sql_type, sql_is_empty, sql_things])
    end
  end

  context 'with a range type, its canonical function and its shell type in separate files' do
    let(:sql_range) { "CREATE TYPE r AS RANGE (subtype = float8, canonical = r_canon);\n" }
    let(:sql_canon) { "CREATE FUNCTION r_canon(r) RETURNS r AS 'r_mod', 'r_canon' LANGUAGE C STRICT IMMUTABLE;\n" }
    let(:sql_shell) { "CREATE TYPE r;\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_r.sql', sql_range)
      create_file_with('integration', '2_r_canon.sql', sql_canon)
      create_file_with('integration', '3_r_shell.sql', sql_shell)
    end

    it 'creates the shell type, the canonical function, then the range type' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_shell, sql_canon, sql_range])
    end
  end

  context 'with the shell types of several base types declared together in one file' do
    let(:sql_type) { "CREATE TYPE b (INPUT = b_in, OUTPUT = b_out);\n" }
    let(:sql_io) do
      <<~SQL
        CREATE FUNCTION b_in(cstring) RETURNS b AS 'b_mod', 'b_in' LANGUAGE C STRICT;
        CREATE FUNCTION b_out(b) RETURNS cstring AS 'b_mod', 'b_out' LANGUAGE C STRICT;
      SQL
    end
    let(:sql_shells) { "CREATE TYPE a;\nCREATE TYPE b;\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_b.sql', sql_type)
      create_file_with('integration', '2_b_io.sql', sql_io)
      create_file_with('integration', '3_shells.sql', sql_shells)
    end

    it 'creates the shell types, the I/O functions, then the full type' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_shells, sql_io, sql_type])
    end
  end

  context 'with a file of comments only' do
    let(:sql_notes) { "-- objects are added here later\n" }
    let(:sql_table) { "CREATE TABLE t (id integer);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_notes.sql', sql_notes)
      create_file_with('integration', '2_t.sql', sql_table)
    end

    it 'loads and runs it along with the other files' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_notes, sql_table])
    end
  end

  context 'with trailing statements naming objects of later files' do
    let(:sql_api) do
      <<~SQL
        CREATE VIEW api AS SELECT 1 AS id;
        GRANT EXECUTE ON FUNCTION f(integer) TO PUBLIC;
        COMMENT ON TABLE t IS 'rows';
      SQL
    end
    let(:sql_f) { "CREATE FUNCTION f(i integer) RETURNS integer LANGUAGE sql RETURN i;\n" }
    let(:sql_t) { "CREATE TABLE t (id integer);\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_api.sql', sql_api)
      create_file_with('integration', '2_f.sql', sql_f)
      create_file_with('integration', '3_t.sql', sql_t)
    end

    it 'creates the granted and commented objects first' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_f, sql_t, sql_api])
    end
  end

  context 'with a table created from a query that a later file reads' do
    let(:sql_report) { "CREATE VIEW report AS SELECT * FROM snapshot;\n" }
    let(:sql_snapshot) { "CREATE TABLE snapshot AS SELECT 1 AS id;\n" }

    before do
      allow(config).to receive(:auto_detect_dependencies).and_return(true)

      create_file_with('integration', '1_report.sql', sql_report)
      create_file_with('integration', '2_snapshot.sql', sql_snapshot)
    end

    it 'creates the table first' do
      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_snapshot, sql_report])
    end
  end

  context 'with mixed file extensions' do
    let(:extensions) { %w[sql txt] }

    it 'loads and resolves objects across different extensions' do
      sql_dep = create_object_fixture('dep', extension: 'txt')
      sql_consumer = create_object_fixture('consumer', deps: ['dep'], extension: 'sql')

      manager.load_files(:before).create_objects

      expect(executed).to eq([sql_dep, sql_consumer])
    end
  end
end
