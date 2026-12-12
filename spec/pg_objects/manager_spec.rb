# frozen_string_literal: true

RSpec.describe PgObjects::Manager do
  include DbObjectHelpers
  include FixtureHelpers

  let(:connection) { double('Connection') } # rubocop: disable RSpec/VerifiedDoubles
  let(:ar) { ActiveRecord::Base }
  let(:fixtures_path) { File.expand_path 'spec/fixtures/objects' }
  let(:extensions) { ['sql'] }
  let(:connection_adapter) { 'PostgreSQL' }

  let(:db_object_factory) { instance_double(PgObjects::DbObjectFactory) }
  let(:db_object) { instance_double(PgObjects::DbObject) }
  let(:config) { PgObjects::Config.config }
  let(:logger) { instance_double(PgObjects::Logger) }

  subject { described_class.new(db_object_factory:, config:, logger:) }

  before do
    allow(subject.logger).to receive(:write)

    allow(ar).to receive(:connection) { connection }
    allow(ar.connection).to receive(:adapter_name).and_return(connection_adapter)
    allow(ar.connection).to receive(:exec_query)
    allow(ar.connection).to receive(:execute)
    allow(ar.connection).to receive(:transaction).and_yield

    allow(subject.config).to receive_messages(
      before_path: File.join(fixtures_path, 'before'),
      after_path: File.join(fixtures_path, 'after'),
      extensions:,
      silent: true
    )

    allow(db_object_factory).to receive(:create_instance).and_return(db_object)
    allow(db_object).to receive_messages(
      :status= => nil,
      status: :new,
      name: '',
      full_name: '',
      object_name: '',
      qualified_object_name: '',
      sql_query: ''
    )
  end

  describe 'db connection' do
    context 'with non pg adapter' do
      let(:connection_adapter) { 'Unknown' }

      it 'does not work' do
        expect { subject.load_files(:before) }.to raise_error(PgObjects::UnsupportedAdapterError)
      end
    end

    it 'is ready to work' do
      expect { subject }.not_to raise_error
    end

    it 'validates the adapter on every load_files call' do
      subject.load_files(:before).load_files(:after)

      expect(ar.connection).to have_received(:adapter_name).twice
    end

    context 'when the adapter becomes unsupported between calls' do
      before { allow(ar.connection).to receive(:adapter_name).and_return('PostgreSQL', 'Unknown') }

      it 're-validates and raises on the second load_files' do
        subject.load_files(:before)

        expect { subject.load_files(:after) }.to raise_error(PgObjects::UnsupportedAdapterError)
      end
    end
  end

  describe 'injected connection' do
    subject { described_class.new(connection: injected_connection, db_object_factory:, config:, logger:) }

    let(:injected_connection) { double('InjectedConnection') } # rubocop: disable RSpec/VerifiedDoubles
    let(:injected_adapter) { 'PostgreSQL' }

    before do
      allow(injected_connection).to receive(:adapter_name).and_return(injected_adapter)
      allow(injected_connection).to receive(:execute)
      allow(injected_connection).to receive(:transaction).and_yield
      allow(db_object).to receive_messages(dependencies: [], sql_query: 'STMT')
    end

    it 'validates the adapter on the injected connection, not the global one', :aggregate_failures do
      subject.load_files(:before)

      expect(injected_connection).to have_received(:adapter_name)
      expect(connection).not_to have_received(:adapter_name)
    end

    it 'executes statements on the injected connection, not the global one', :aggregate_failures do
      subject.load_files(:before).create_objects

      expect(injected_connection).to have_received(:execute).at_least(:once)
      expect(connection).not_to have_received(:execute)
    end

    it 'opens the transaction on the injected connection, not the global one', :aggregate_failures do
      subject.load_files(:before).create_objects

      expect(injected_connection).to have_received(:transaction).once
      expect(connection).not_to have_received(:transaction)
    end

    context 'when the injected connection adapter is not PostgreSQL' do
      let(:injected_adapter) { 'Mysql2' }

      it 'raises UnsupportedAdapterError even though the global adapter is PostgreSQL' do
        expect { subject.load_files(:before) }.to raise_error(PgObjects::UnsupportedAdapterError)
      end
    end
  end

  describe 'create objects' do
    it 'loads sql files in directory tree' do
      subject.load_files(:before)
      expect(subject.objects.size).to eq(fixtures_list(:before, extensions.first).size)
    end

    it 'resets the object list on each load_files call instead of appending' do
      subject.load_files(:before).load_files(:after)
      expect(subject.objects.size).to eq(fixtures_list(:after, extensions.first).size)
    end

    it 'loads files in sorted path order', :aggregate_failures do
      loaded_paths = []
      allow(db_object_factory).to receive(:create_instance) { |path|
        loaded_paths << path
        db_object
      }

      subject.load_files(:before)

      expect(loaded_paths.size).to be > 1
      expect(loaded_paths).to eq(loaded_paths.sort)
    end

    context 'with ambiguous dependencies' do
      let(:extensions) { %w[sql sql_amb] }

      before do
        allow(db_object).to receive_messages(
          dependencies: ['simple_function'],
          name: 'simple_function'
        )
      end

      it 'throws error' do
        expect { subject.load_files(:before).create_objects }.to raise_error(PgObjects::AmbiguousDependencyError, /simple_function/)
      end
    end

    context 'with non-existent dependencies' do
      let(:extensions) { %w[sql sql_dne] }

      before do
        allow(db_object).to receive_messages(
          dependencies: ['sdlkfjwelkrj'],
          name: 'simple_function'
        )
      end

      it 'throws error' do
        expect { subject.load_files(:before).create_objects }.to raise_error(PgObjects::DependencyNotExistError, 'sdlkfjwelkrj')
      end
    end

    context 'with cyclic dependencies' do
      let(:extensions) { %w[sql_clc] }

      before do
        allow(db_object).to receive_messages(
          dependencies: ['cyclic_dependence'],
          name: 'cyclic_dependence',
          status: :processing
        )
      end

      it 'throws error' do
        expect { subject.load_files(:before).create_objects }.to raise_error(PgObjects::CyclicDependencyError, 'cyclic_dependence')
      end
    end

    context 'when objects share a dependency' do
      let(:db_object_class) do
        Class.new do
          attr_accessor :status, :name, :dependencies, :sql_query
          attr_reader :full_name, :object_name, :qualified_object_name

          def initialize(name:, dependencies: [], sql_query: '')
            @name = name
            @full_name = name
            @object_name = name
            @qualified_object_name = name
            @dependencies = dependencies
            @sql_query = sql_query
            @status = :new
          end
        end
      end

      let(:obj_a) { db_object_class.new(name: 'a', dependencies: ['c'], sql_query: 'A') }
      let(:obj_b) { db_object_class.new(name: 'b', dependencies: ['c'], sql_query: 'B') }
      let(:obj_c) { db_object_class.new(name: 'c', sql_query: 'C') }

      before { subject.objects.push(obj_a, obj_b, obj_c) }

      it 'executes the shared dependency only once', :aggregate_failures do
        subject.create_objects

        expect(ar.connection).to have_received(:execute).with('C').once
        expect(ar.connection).to have_received(:execute).with('A').once
        expect(ar.connection).to have_received(:execute).with('B').once
      end

      it 'marks the shared dependency as done' do
        subject.create_objects

        expect(obj_c.status).to eq(:done)
      end
    end

    context 'with real objects loaded from files' do
      let(:db_object_factory) { PgObjects::DbObjectFactory.new }
      let(:before_dir) { File.join(fixtures_path, 'sql_body_check') }

      let(:sql_bodies) do
        {
          'alpha.sql' => "CREATE FUNCTION alpha() RETURNS integer AS $$ SELECT 1; $$ LANGUAGE sql;\n",
          'beta.sql' => "CREATE FUNCTION beta() RETURNS integer AS $$ SELECT 2; $$ LANGUAGE sql;\n",
          'gamma.sql' => "CREATE FUNCTION gamma() RETURNS integer AS $$ SELECT 3; $$ LANGUAGE sql;\n"
        }
      end

      before do
        allow(db_object_factory).to receive(:create_instance).and_call_original
        allow(subject.config).to receive(:before_path).and_return(before_dir)

        sql_bodies.each { |name, body| create_file_with('sql_body_check', name, body) }
      end

      it 'passes each fixture file\'s exact SQL body to connection.execute', :aggregate_failures do
        subject.load_files(:before).create_objects

        sql_bodies.each_value do |body|
          expect(ar.connection).to have_received(:execute).with(body).once
        end
        expect(ar.connection).to have_received(:execute).exactly(sql_bodies.size).times
      end
    end

    context 'when objects are added between create_objects calls' do
      let(:db_object_class) do
        Class.new do
          attr_accessor :status, :name, :dependencies, :sql_query
          attr_reader :full_name, :object_name, :qualified_object_name

          def initialize(name:, dependencies: [], sql_query: '')
            @name = name
            @full_name = name
            @object_name = name
            @qualified_object_name = name
            @dependencies = dependencies
            @sql_query = sql_query
            @status = :new
          end
        end
      end

      let(:obj_a) { db_object_class.new(name: 'a', sql_query: 'A') }
      let(:obj_b) { db_object_class.new(name: 'b', dependencies: ['c'], sql_query: 'B') }
      let(:obj_c) { db_object_class.new(name: 'c', sql_query: 'C') }

      it 'resolves dependencies against objects added after the previous run', :aggregate_failures do
        subject.objects.push(obj_a)
        subject.create_objects

        subject.objects.push(obj_b, obj_c)
        subject.create_objects

        expect(ar.connection).to have_received(:execute).with('B').once
        expect(ar.connection).to have_received(:execute).with('C').once
      end
    end

    context 'when create_objects is called twice' do
      let(:db_object_class) do
        Class.new do
          attr_accessor :status, :name, :dependencies, :sql_query
          attr_reader :full_name, :object_name, :qualified_object_name

          def initialize(name:, sql_query: '')
            @name = name
            @full_name = name
            @object_name = name
            @qualified_object_name = name
            @dependencies = []
            @sql_query = sql_query
            @status = :new
          end
        end
      end

      let(:obj_x) { db_object_class.new(name: 'x', sql_query: 'X') }
      let(:obj_y) { db_object_class.new(name: 'y', sql_query: 'Y') }

      before { subject.objects.push(obj_x, obj_y) }

      it 'does not re-execute objects that are already done', :aggregate_failures do
        subject.create_objects
        subject.create_objects

        expect(ar.connection).to have_received(:execute).with('X').once
        expect(ar.connection).to have_received(:execute).with('Y').once
      end
    end
  end

  describe 'auto-detected dependencies' do
    let(:executed) { [] }
    let(:auto_detect) { true }

    before do
      allow(subject.config).to receive(:auto_detect_dependencies).and_return(auto_detect)
      allow(subject.logger).to receive(:debug)
      allow(connection).to receive(:execute) { |sql| executed << sql }
    end

    it 'creates a referenced object before the referrer' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    it 'skips a reference that matches no loaded object' do
      subject.objects.push(stub_db_object('consumer', references: [build_reference(:relation, 'users')]))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER])
    end

    it 'skips a self-reference instead of reporting a cycle' do
      subject.objects.push(stub_db_object('v', kind: :relation, references: [build_reference(:relation, 'v')]))

      subject.create_objects

      expect(executed).to eq(%w[V])
    end

    it 'depends on every candidate when a reference is ambiguous', :aggregate_failures do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(
        consumer,
        stub_db_object('f_int', kind: :function, object_name: 'f'),
        stub_db_object('f_text', kind: :function, object_name: 'f')
      )

      subject.create_objects

      expect(executed.first(2)).to contain_exactly('F_INT', 'F_TEXT')
      expect(executed.last).to eq('CONSUMER')
    end

    it 'matches only objects of the referenced kind' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'foo')])
      subject.objects.push(
        consumer,
        stub_db_object('foo_table', kind: :relation, object_name: 'foo'),
        stub_db_object('foo_fn', kind: :function, object_name: 'foo')
      )

      subject.create_objects

      expect(executed).to eq(%w[FOO_FN CONSUMER FOO_TABLE])
    end

    it 'resolves a relation reference to a relation' do
      consumer = stub_db_object('consumer', references: [build_reference(:relation, 'users')])
      subject.objects.push(consumer, stub_db_object('users', kind: :relation))

      subject.create_objects

      expect(executed).to eq(%w[USERS CONSUMER])
    end

    it 'resolves a type reference to a relation, whose row type shares its name' do
      consumer = stub_db_object('consumer', references: [build_reference(:type, 'users')])
      subject.objects.push(consumer, stub_db_object('users', kind: :relation))

      subject.create_objects

      expect(executed).to eq(%w[USERS CONSUMER])
    end

    it 'does not resolve a relation reference to a type' do
      consumer = stub_db_object('consumer', references: [build_reference(:relation, 'status')])
      subject.objects.push(consumer, stub_db_object('status', kind: :type))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER STATUS])
    end

    it 'never matches objects without a kind' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(consumer, stub_db_object('f'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F])
    end

    it 'resolves a reference that accepts a shell type to the shell type only' do
      consumer = stub_db_object('b_in', kind: :function, references: [build_reference(:type, 'b', accepts_shell: true)])
      subject.objects.push(
        stub_db_object('b', kind: :type, references: [build_reference(:function, 'b_in')]),
        consumer,
        stub_db_object('b_shell', kind: :type, object_name: 'b', shell_type: true)
      )

      subject.create_objects

      expect(executed).to eq(%w[B_SHELL B_IN B])
    end

    it 'resolves a reference that accepts a shell type to a shell type declared by a later statement of a file' do
      consumer = stub_db_object('b_in', kind: :function, references: [build_reference(:type, 'b', accepts_shell: true)])
      subject.objects.push(
        stub_db_object('b', kind: :type, references: [build_reference(:function, 'b_in')]),
        consumer,
        stub_db_object('types', kind: :function, object_name: 'x', extra_definitions: [build_definition(:type, 'b', shell: true)])
      )

      subject.create_objects

      expect(executed).to eq(%w[TYPES B_IN B])
    end

    it 'resolves a reference that accepts a shell type to nothing when the file declares the shell type itself' do
      io = stub_db_object(
        'b_io', kind: :type, object_name: 'b', shell_type: true,
                references: [build_reference(:type, 'b', accepts_shell: true)], extra_definitions: [build_definition(:function, 'b_in')]
      )
      subject.objects.push(stub_db_object('b', kind: :type, references: [build_reference(:function, 'b_in')]), io)

      subject.create_objects

      expect(executed).to eq(%w[B_IO B])
    end

    it 'does not take a file that declares a shell type and then defines it fully for a shell type' do
      consumer = stub_db_object('b_in', kind: :function, references: [build_reference(:type, 'b', accepts_shell: true)])
      subject.objects.push(
        consumer,
        stub_db_object('b_all', kind: :type, object_name: 'b', shell_type: true, extra_definitions: [build_definition(:type, 'b')]),
        stub_db_object('b_shell', kind: :type, object_name: 'b', shell_type: true)
      )

      subject.create_objects

      expect(executed).to eq(%w[B_SHELL B_IN B_ALL])
    end

    it 'resolves a reference that accepts a shell type to every candidate when none is a shell type' do
      consumer = stub_db_object('consumer', references: [build_reference(:type, 'b', accepts_shell: true)])
      subject.objects.push(consumer, stub_db_object('b', kind: :type))

      subject.create_objects

      expect(executed).to eq(%w[B CONSUMER])
    end

    it 'resolves a reference that needs the full type to the shell type and the full definition', :aggregate_failures do
      consumer = stub_db_object('consumer', references: [build_reference(:type, 'b')])
      subject.objects.push(
        consumer, stub_db_object('b', kind: :type), stub_db_object('b_shell', kind: :type, object_name: 'b', shell_type: true)
      )

      subject.create_objects

      expect(executed.first(2)).to contain_exactly('B', 'B_SHELL')
      expect(executed.last).to eq('CONSUMER')
    end

    it 'never matches objects whose name could not be parsed' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      unparsed = stub_db_object('f', kind: :function)
      unparsed.object_name = nil
      unparsed.qualified_object_name = nil
      subject.objects.push(consumer, unparsed)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F])
    end

    it 'resolves a schema-qualified reference to the object in that schema' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'app.thing')])
      subject.objects.push(
        consumer,
        stub_db_object('audit_thing', kind: :function, object_name: 'thing', schema: 'audit'),
        stub_db_object('app_thing', kind: :function, object_name: 'thing', schema: 'app')
      )

      subject.create_objects

      expect(executed).to eq(%w[APP_THING CONSUMER AUDIT_THING])
    end

    it 'does not resolve an unqualified reference to an object in a non-public schema' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'thing')])
      subject.objects.push(consumer, stub_db_object('app_thing', kind: :function, object_name: 'thing', schema: 'app'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER APP_THING])
    end

    it 'resolves an unqualified reference to a public-qualified object' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'thing')])
      subject.objects.push(consumer, stub_db_object('thing', kind: :function, schema: 'public'))

      subject.create_objects

      expect(executed).to eq(%w[THING CONSUMER])
    end

    it 'resolves a public-qualified reference to an unqualified object' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'public.thing')])
      subject.objects.push(consumer, stub_db_object('thing', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[THING CONSUMER])
    end

    it 'skips a reference into the other event set' do
      before_dir = File.join(fixtures_path, 'auto_detect', 'before')
      after_dir = File.join(fixtures_path, 'auto_detect', 'after')
      create_file_with(File.join('auto_detect', 'before'), 'f.sql', '')
      create_file_with(File.join('auto_detect', 'after'), 'consumer.sql', '')
      stubs = {
        'f' => stub_db_object('f', kind: :function),
        'consumer' => stub_db_object('consumer', references: [build_reference(:function, 'f')])
      }
      allow(subject.config).to receive_messages(before_path: before_dir, after_path: after_dir)
      allow(db_object_factory).to receive(:create_instance) { |path| stubs.fetch(File.basename(path, '.*')) }

      subject.load_files(:before).create_objects
      subject.load_files(:after).create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    it 'resolves a reference to an object defined by a later statement of a file' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[SCHEMA CONSUMER])
    end

    it 'resolves a type reference to a relation defined by a later statement of a file' do
      consumer = stub_db_object('consumer', references: [build_reference(:type, 'v')])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:relation, 'v')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[SCHEMA CONSUMER])
    end

    it 'skips a reference to an object defined by a later statement of the referring file' do
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             references: [build_reference(:function, 'f')],
                                             extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(schema_file)

      subject.create_objects

      expect(executed).to eq(%w[SCHEMA])
    end

    it 'counts a file defining several overloads of a name as a single candidate' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      overloads = stub_db_object('overloads', kind: :function, object_name: 'f',
                                              extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(consumer, overloads)

      subject.create_objects

      expect(subject.logger).to have_received(:debug).with('detected dependency consumer -> f (overloads.sql)')
    end

    it 'reports a cycle formed by detected dependencies' do
      subject.objects.push(
        stub_db_object('a', kind: :function, references: [build_reference(:function, 'b')]),
        stub_db_object('b', kind: :function, references: [build_reference(:function, 'a')])
      )

      expect { subject.create_objects }.to raise_error(PgObjects::CyclicDependencyError, 'a -> b -> a')
    end

    it 'keeps explicit depends_on strict' do
      subject.objects.push(stub_db_object('consumer', dependencies: ['missing']))

      expect { subject.create_objects }.to raise_error(PgObjects::DependencyNotExistError, /missing/)
    end

    it 'logs a detected edge with its single candidate file' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(subject.logger).to have_received(:debug).with('detected dependency consumer -> f (f.sql)')
    end

    it 'logs a detected edge with every candidate file' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(
        consumer,
        stub_db_object('f_int', kind: :function, object_name: 'f'),
        stub_db_object('f_text', kind: :function, object_name: 'f')
      )

      subject.create_objects

      expect(subject.logger).to have_received(:debug)
        .with('detected dependency consumer -> f (2 candidates: f_int.sql, f_text.sql)')
    end

    it 'logs a repeated reference once' do
      reference = build_reference(:function, 'f')
      subject.objects.push(stub_db_object('consumer', references: [reference, reference]), stub_db_object('f', kind: :function))

      subject.create_objects

      expect(subject.logger).to have_received(:debug).once
    end

    it 'does not log skipped references' do
      subject.objects.push(
        stub_db_object('v', kind: :relation, references: [build_reference(:relation, 'v'), build_reference(:relation, 'users')])
      )

      subject.create_objects

      expect(subject.logger).not_to have_received(:debug)
    end

    it 'drops a detected edge to an object listed in ignore_dependency' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f'])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F])
    end

    it 'drops a detected edge to an object ignored by its full path' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')],
                                            ignored_dependencies: ['/objects/f_file.sql'])
      subject.objects.push(consumer, stub_db_object('f_file', kind: :function, object_name: 'f'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F_FILE])
    end

    it 'drops a detected edge to an object ignored by its file name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f_file'])
      subject.objects.push(consumer, stub_db_object('f_file', kind: :function, object_name: 'f'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F_FILE])
    end

    it 'drops a detected edge to an object ignored by its schema-qualified name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')],
                                            ignored_dependencies: ['public.f'])
      subject.objects.push(consumer, stub_db_object('f_file', kind: :function, object_name: 'f', schema: 'public'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F_FILE])
    end

    it 'drops a detected edge to an object ignored by its object name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'app.f')], ignored_dependencies: ['f'])
      subject.objects.push(consumer, stub_db_object('f_file', kind: :function, object_name: 'f', schema: 'app'))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F_FILE])
    end

    it 'drops a detected edge ignored by the referenced name of an object defined later in a file' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f'])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER SCHEMA])
    end

    it 'drops a detected edge to an object defined later in a file ignored by its public-qualified name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['public.f'])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER SCHEMA])
    end

    it 'drops a public-qualified detected edge to an object defined later in a file ignored by its plain name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'public.f')], ignored_dependencies: ['f'])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER SCHEMA])
    end

    it 'drops a detected edge to an object defined later in a file ignored by its object name' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'app.f')], ignored_dependencies: ['f'])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f', 'app.f')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER SCHEMA])
    end

    it 'drops a detected edge to a relation defined later in a file ignored by a kindless name' do
      consumer = stub_db_object('consumer', references: [build_reference(:relation, 'foo')], ignored_dependencies: ['foo'])
      schema_file = stub_db_object('schema', kind: :function, object_name: 'g',
                                             extra_definitions: [build_definition(:relation, 'foo')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER SCHEMA])
    end

    it 'keeps a detected edge to an object defined later in a file when another later object is ignored' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['g'])
      schema_file = stub_db_object('schema', kind: :relation, object_name: 't',
                                             extra_definitions: [build_definition(:function, 'f'),
                                                                 build_definition(:function, 'g')])
      subject.objects.push(consumer, schema_file)

      subject.create_objects

      expect(executed).to eq(%w[SCHEMA CONSUMER])
    end

    it 'keeps the candidates of an ambiguous reference that are not ignored' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f_int'])
      subject.objects.push(
        consumer,
        stub_db_object('f_int', kind: :function, object_name: 'f'),
        stub_db_object('f_text', kind: :function, object_name: 'f')
      )

      subject.create_objects

      expect(executed).to eq(%w[F_TEXT CONSUMER F_INT])
    end

    it 'keeps detected edges to objects that are not ignored' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f'), build_reference(:function, 'g')],
                                            ignored_dependencies: ['g'])
      subject.objects.push(consumer, stub_db_object('g', kind: :function), stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER G])
    end

    it 'skips ignore entries that match nothing' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['missing'])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    it 'keeps an explicit depends_on on an ignored object' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')],
                                            dependencies: ['f'], ignored_dependencies: ['f'])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    it 'logs an ignored detected edge instead of a detected one', :aggregate_failures do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f'])
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(subject.logger).to have_received(:debug).with('ignored detected dependency consumer -> f (f.sql)').once
      expect(subject.logger).to have_received(:debug).once
    end

    it 'logs the ignored and the kept candidates of an ambiguous reference', :aggregate_failures do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], ignored_dependencies: ['f_int'])
      subject.objects.push(
        consumer,
        stub_db_object('f_int', kind: :function, object_name: 'f'),
        stub_db_object('f_text', kind: :function, object_name: 'f')
      )

      subject.create_objects

      expect(subject.logger).to have_received(:debug).with('ignored detected dependency consumer -> f (f_int.sql)')
      expect(subject.logger).to have_received(:debug).with('detected dependency consumer -> f (f_text.sql)')
    end

    it 'skips detection for an object with no_auto_dependencies', :aggregate_failures do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')], no_auto_dependencies: true)
      allow(consumer).to receive(:references).and_call_original
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[CONSUMER F])
      expect(consumer).not_to have_received(:references)
    end

    it 'keeps explicit depends_on of an object with no_auto_dependencies' do
      consumer = stub_db_object('consumer', dependencies: ['f'], no_auto_dependencies: true)
      subject.objects.push(consumer, stub_db_object('f', kind: :function))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    it 'still resolves references to an object with no_auto_dependencies' do
      consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
      subject.objects.push(consumer, stub_db_object('f', kind: :function, no_auto_dependencies: true))

      subject.create_objects

      expect(executed).to eq(%w[F CONSUMER])
    end

    context 'when auto_detect_dependencies is disabled' do
      let(:auto_detect) { false }

      it 'ignores references and keeps the load order', :aggregate_failures do
        consumer = stub_db_object('consumer', references: [build_reference(:function, 'f')])
        allow(consumer).to receive(:references).and_call_original
        subject.objects.push(consumer, stub_db_object('f', kind: :function))

        subject.create_objects

        expect(executed).to eq(%w[CONSUMER F])
        expect(consumer).not_to have_received(:references)
      end
    end
  end

  describe 'transaction handling' do
    before { allow(db_object).to receive_messages(dependencies: [], sql_query: 'STMT') }

    it 'executes every statement inside the wrapping transaction', :aggregate_failures do
      inside_transaction = false
      statement_states = []
      allow(connection).to receive(:transaction) do |&block|
        inside_transaction = true
        block.call.tap { inside_transaction = false }
      end
      allow(connection).to receive(:execute) { statement_states << inside_transaction }

      subject.load_files(:before).create_objects

      expect(statement_states).not_to be_empty
      expect(statement_states).to all(be(true))
    end

    it 'opens a single transaction per run' do
      subject.load_files(:before).create_objects

      expect(connection).to have_received(:transaction).once
    end

    context 'when a statement fails mid-run' do
      before do
        calls = 0
        allow(connection).to receive(:execute) do
          calls += 1
          raise ActiveRecord::StatementInvalid, 'boom' if calls == 2
        end
      end

      it 'propagates ActiveRecord::StatementInvalid out of the transaction so it rolls back', :aggregate_failures do
        expect { subject.load_files(:before).create_objects }.to raise_error(ActiveRecord::StatementInvalid)

        expect(connection).to have_received(:transaction).once
        expect(connection).to have_received(:execute).twice
      end
    end

    context 'when transactional is disabled' do
      before { allow(subject.config).to receive(:transactional).and_return(false) }

      it 'executes statements without a wrapping transaction', :aggregate_failures do
        subject.load_files(:before).create_objects

        expect(connection).not_to have_received(:transaction)
        expect(connection).to have_received(:execute).at_least(:once)
      end
    end
  end
end
