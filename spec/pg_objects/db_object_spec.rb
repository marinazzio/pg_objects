# frozen_string_literal: true

RSpec.describe PgObjects::DbObject do
  include FixtureHelpers

  subject(:db_object) { described_class.new(file_path) }

  let(:file_path) { fixtures_list(:before, 'sql').grep(/uniquely_named_function/).first }

  it 'has name equal to the extensionless file name' do
    expect(db_object.name).to eq(File.basename(file_path, '.*'))
  end

  it 'has full_name equal to the full path of the file with extension' do
    expect(db_object.full_name).to eq(file_path)
  end

  it 'starts with :new status' do
    expect(db_object.status).to eq(:new)
  end

  it 'keeps the status passed to the constructor' do
    expect(described_class.new(file_path, :done).status).to eq(:done)
  end

  it 'has sql_query equal to the file content' do
    expect(db_object.sql_query).to eq(File.read(file_path))
  end

  it 'memoizes sql_query after the first read' do
    create_file_with 'db_object', 'memoized.sql', 'SELECT 1;'
    path = fixtures_list('db_object', 'sql').grep(/memoized/).first
    object = described_class.new(path)

    first_read = object.sql_query
    create_file_with 'db_object', 'memoized.sql', 'SELECT 2;'

    expect(object.sql_query).to eq(first_read)
  end

  it 'returns itself from create' do
    expect(db_object.create).to be(db_object)
  end

  it 'transitions the status from :new to :pending on create' do
    expect { db_object.create }.to change(db_object, :status).from(:new).to(:pending)
  end

  it 'sets object_name parsed from the query on create' do
    expect(db_object.create.object_name).to eq('my_function')
  end

  it 'sets qualified_object_name equal to object_name when the object has no schema' do
    expect(db_object.create.qualified_object_name).to eq('my_function')
  end

  it 'has no dependencies when the source has no directives' do
    expect(db_object.create.dependencies).to eq([])
  end

  it 'has the kind of the parsed object' do
    expect(db_object.create.kind).to eq(:function)
  end

  it 'has no references when nothing is detected' do
    expect(db_object.create.references).to eq([])
  end

  it 'has the definition of the parsed object' do
    expect(db_object.create.definitions)
      .to eq([PgObjects::ParsedObject::Definition.new(kind: :function, name: 'my_function', qualified_name: 'my_function')])
  end

  context 'with an injected parser' do
    subject(:db_object) { described_class.new(file_path, parser:) }

    let(:parser) do
      instance_double(PgObjects::Parser, fetch_references: [reference], fetch_definitions: [definition], fetch_directives: directives)
    end
    let(:directives) { { depends_on: ['a'], ignore_dependency: ['b'], no_auto_dependencies: true } }
    let(:reference) { PgObjects::ParsedObject::Reference.new(kind: :relation, name: 't') }
    let(:definition) { PgObjects::ParsedObject::Definition.new(kind: :relation, name: 'u', qualified_name: 'u') }

    it 'returns the references fetched by the parser' do
      expect(db_object.references).to eq([reference])
    end

    it 'memoizes the references' do
      2.times { db_object.references }

      expect(parser).to have_received(:fetch_references).once
    end

    it 'returns the definitions fetched by the parser' do
      expect(db_object.definitions).to eq([definition])
    end

    it 'memoizes the definitions' do
      2.times { db_object.definitions }

      expect(parser).to have_received(:fetch_definitions).once
    end

    it 'reads all directives with a single parser call', :aggregate_failures do
      expect([db_object.dependencies, db_object.ignored_dependencies, db_object.no_auto_dependencies?])
        .to eq([['a'], ['b'], true])
      expect(parser).to have_received(:fetch_directives).once
    end

    it 'does not expose the raw directives' do
      expect(db_object).not_to respond_to(:directives)
    end
  end

  context 'when the source declares a shell type' do
    let(:file_path) do
      create_file_with 'db_object', 'shell.sql', 'CREATE TYPE b;'
      fixtures_list('db_object', 'sql').grep(/shell/).first
    end

    it 'has a shell type definition' do
      expect(db_object.create.definitions)
        .to eq([PgObjects::ParsedObject::Definition.new(kind: :type, name: 'b', qualified_name: 'b', shell: true)])
    end
  end

  context 'when the source has comments only' do
    let(:file_path) do
      create_file_with 'db_object', 'comments_only.sql', "-- nothing to create yet\n"
      fixtures_list('db_object', 'sql').grep(/comments_only/).first
    end

    it 'leaves object_name nil but still transitions to :pending', :aggregate_failures do
      db_object.create

      expect(db_object.object_name).to be_nil
      expect(db_object.status).to eq(:pending)
    end

    it 'has no kind, references or definitions', :aggregate_failures do
      db_object.create

      expect(db_object.kind).to be_nil
      expect(db_object.references).to eq([])
      expect(db_object.definitions).to eq([])
    end
  end

  context 'when the source cannot be parsed into a known object' do
    let(:file_path) do
      create_file_with 'db_object', 'unparseable.sql', 'SELECT 1;'
      fixtures_list('db_object', 'sql').grep(/unparseable/).first
    end

    it 'leaves object_name nil but still transitions to :pending', :aggregate_failures do
      db_object.create

      expect(db_object.object_name).to be_nil
      expect(db_object.qualified_object_name).to be_nil
      expect(db_object.status).to eq(:pending)
    end

    it 'has no kind and no references', :aggregate_failures do
      db_object.create

      expect(db_object.kind).to be_nil
      expect(db_object.references).to eq([])
    end
  end

  context 'when the source has depends_on directives' do
    let(:file_path) do
      create_file_with 'db_object', 'dependent.sql', <<~SQL
        --!depends_on another
        SELECT 1;
      SQL
      fixtures_list('db_object', 'sql').grep(/dependent/).first
    end

    it 'returns the parsed dependency names' do
      expect(db_object.create.dependencies).to include('another')
    end
  end

  it 'has no ignored dependencies when the source has no directives' do
    expect(db_object.create.ignored_dependencies).to eq([])
  end

  it 'keeps auto-detected dependencies enabled when the source has no directives' do
    expect(db_object.create.no_auto_dependencies?).to be(false)
  end

  context 'when the source has ignore_dependency and no_auto_dependencies directives' do
    let(:file_path) do
      create_file_with 'db_object', 'escaped.sql', <<~SQL
        --!ignore_dependency foo, bar
        --!no_auto_dependencies
        SELECT 1;
      SQL
      fixtures_list('db_object', 'sql').grep(/escaped/).first
    end

    it 'returns the names of ignored dependencies' do
      expect(db_object.create.ignored_dependencies).to eq(%w[foo bar])
    end

    it 'disables auto-detected dependencies' do
      expect(db_object.create.no_auto_dependencies?).to be(true)
    end
  end
end
