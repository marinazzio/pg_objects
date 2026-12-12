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
