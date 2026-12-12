# frozen_string_literal: true

RSpec.describe 'Manager against a real PostgreSQL database' do
  include FixtureHelpers

  let(:logger) { instance_double(PgObjects::Logger, write: nil, debug: nil) }
  let(:config) { PgObjects::Config.config }
  let(:objects_path) { File.join(fixtures_root_path, 'pg') }
  let(:auto_detect) { false }
  let(:transactional) { true }

  let(:manager) do
    PgObjects::Manager.new(db_object_factory: PgObjects::DbObjectFactory.new, config:, logger:, connection: scratch_connection)
  end

  subject(:create_objects) { manager.load_files(:before).create_objects }

  before do
    FileUtils.rm_rf(objects_path)

    allow(config).to receive_messages(
      before_path: objects_path, extensions: ['sql'], silent: true, transactional:, auto_detect_dependencies: auto_detect
    )
  end

  # Files are loaded in sorted path order, so in every fixture set below the
  # dependent file sorts before the file it needs.
  context 'with a view listing its table in depends_on' do
    before do
      create_file_with('pg', 'a_active_users.sql', <<~SQL)
        --!depends_on users
        CREATE VIEW active_users AS SELECT id FROM users WHERE active;
      SQL
      create_file_with('pg', 'b_users.sql', 'CREATE TABLE users (id bigint PRIMARY KEY, active boolean NOT NULL);')
    end

    it 'creates the table before the view' do
      create_objects

      expect(scratch_connection.select_value('SELECT count(*) FROM active_users')).to eq(0)
    end
  end

  context 'with a view on a table and no depends_on' do
    before do
      create_file_with('pg', 'a_active_users.sql', 'CREATE VIEW active_users AS SELECT id FROM users WHERE active;')
      create_file_with('pg', 'b_users.sql', 'CREATE TABLE users (id bigint PRIMARY KEY, active boolean NOT NULL);')
    end

    it 'is rejected by PostgreSQL in file order', :aggregate_failures do
      expect { create_objects }.to raise_error(ActiveRecord::StatementInvalid) { |error|
        expect(error.cause).to be_a(PG::UndefinedTable)
      }
    end
  end

  context 'with an auto-detected chain view -> SQL function -> table -> domain' do
    let(:auto_detect) { true }

    before do
      create_file_with('pg', '0_audit_log.sql', 'CREATE TABLE audit_log (id bigint PRIMARY KEY);')
      create_file_with('pg', 'a_order_report.sql', 'CREATE VIEW order_report AS SELECT order_total() AS total;')
      create_file_with('pg', 'b_order_total.sql', <<~SQL)
        CREATE FUNCTION order_total() RETURNS numeric LANGUAGE sql AS $$ SELECT coalesce(sum(amount), 0) FROM orders $$;
      SQL
      create_file_with('pg', 'c_orders.sql', <<~SQL)
        CREATE TABLE orders (id bigint PRIMARY KEY, amount positive_amount NOT NULL);
        CREATE INDEX orders_amount_idx ON orders (amount);
      SQL
      create_file_with('pg', 'd_positive_amount.sql', 'CREATE DOMAIN positive_amount AS numeric CHECK (VALUE > 0);')
    end

    it 'creates every object after the ones it refers to' do
      create_objects
      scratch_connection.execute('INSERT INTO orders VALUES (1, 2.5), (2, 4)')

      expect(scratch_connection.select_value('SELECT total FROM order_report')).to eq(6.5)
    end

    context 'when detection is off' do
      let(:auto_detect) { false }

      it 'is rejected by PostgreSQL in file order and rolls back the files run before', :aggregate_failures do
        expect { create_objects }.to raise_error(ActiveRecord::StatementInvalid) { |error|
          expect(error.cause).to be_a(PG::UndefinedFunction)
        }
        expect(scratch_connection.tables).to be_empty
      end
    end

    context 'when detection is off and the run is not transactional' do
      let(:auto_detect) { false }
      let(:transactional) { false }

      it 'keeps the files run before the failure', :aggregate_failures do
        expect { create_objects }.to raise_error(ActiveRecord::StatementInvalid)
        expect(scratch_connection.tables).to eq(['audit_log'])
      end
    end
  end

  context 'with a BEGIN ATOMIC function body referring to a table' do
    let(:auto_detect) { true }

    before do
      skip 'BEGIN ATOMIC function bodies need PostgreSQL 14+' if server_version_num < 140_000

      create_file_with('pg', 'a_order_count.sql', <<~SQL)
        CREATE FUNCTION order_count() RETURNS bigint LANGUAGE sql
        BEGIN ATOMIC
          SELECT count(*) FROM orders;
        END;
      SQL
      create_file_with('pg', 'b_orders.sql', 'CREATE TABLE orders (id bigint PRIMARY KEY);')
    end

    it 'creates the table before the function' do
      create_objects

      expect(scratch_connection.select_value('SELECT order_count()')).to eq(0)
    end
  end

  context 'with two mutually recursive PL/pgSQL functions' do
    let(:auto_detect) { true }

    before do
      create_file_with('pg', 'a_is_even.sql', <<~SQL)
        CREATE FUNCTION is_even(n integer) RETURNS boolean LANGUAGE plpgsql AS $$
        BEGIN
          IF n = 0 THEN RETURN true; END IF;
          RETURN is_odd(n - 1);
        END
        $$;
      SQL
      create_file_with('pg', 'b_is_odd.sql', <<~SQL)
        CREATE FUNCTION is_odd(n integer) RETURNS boolean LANGUAGE plpgsql AS $$
        BEGIN
          IF n = 0 THEN RETURN false; END IF;
          RETURN is_even(n - 1);
        END
        $$;
      SQL
    end

    it 'creates both functions, which PostgreSQL accepts in either order' do
      create_objects

      expect(scratch_connection.select_value('SELECT is_even(10) AND is_odd(7)')).to be(true)
    end
  end

  context 'with two mutually recursive SQL-language functions' do
    let(:auto_detect) { true }
    let(:ping_directives) { '' }
    let(:pong_directives) { '' }

    before do
      create_file_with('pg', 'a_ping.sql', <<~SQL)
        #{ping_directives}
        CREATE FUNCTION ping(n integer) RETURNS integer LANGUAGE sql AS $$ SELECT CASE WHEN n = 0 THEN 0 ELSE pong(n - 1) END $$;
      SQL
      create_file_with('pg', 'b_pong.sql', <<~SQL)
        #{pong_directives}
        CREATE FUNCTION pong(n integer) RETURNS integer LANGUAGE sql AS $$ SELECT CASE WHEN n = 0 THEN 0 ELSE ping(n - 1) END $$;
      SQL
    end

    it 'raises CyclicDependencyError before running any SQL', :aggregate_failures do
      expect { create_objects }.to raise_error(PgObjects::CyclicDependencyError, 'a_ping -> b_pong -> a_ping')
      expect(scratch_connection.select_value(<<~SQL.squish)).to eq(0)
        SELECT count(*) FROM pg_proc WHERE proname IN ('ping', 'pong') AND pronamespace = current_schema()::regnamespace
      SQL
    end

    context 'when ping ignores its dependency on pong' do
      let(:ping_directives) { '--!ignore_dependency pong' }

      it 'is rejected by PostgreSQL when ping is created first', :aggregate_failures do
        expect { create_objects }.to raise_error(ActiveRecord::StatementInvalid, /function pong\(integer\) does not exist/) { |error|
          expect(error.cause).to be_a(PG::UndefinedFunction)
        }
      end
    end

    context 'when pong ignores its dependency on ping' do
      let(:pong_directives) { '--!ignore_dependency ping' }

      it 'is rejected by PostgreSQL when pong is created first', :aggregate_failures do
        expect { create_objects }.to raise_error(ActiveRecord::StatementInvalid, /function ping\(integer\) does not exist/) { |error|
          expect(error.cause).to be_a(PG::UndefinedFunction)
        }
      end
    end
  end
end
