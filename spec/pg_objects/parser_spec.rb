# frozen_string_literal: true

RSpec.describe PgObjects::Parser do
  include SourceHelpers
  include DbObjectHelpers

  using RSpec::Parameterized::TableSyntax

  subject { described_class.new.load(source) }

  context 'with depends_on directives' do
    let(:source) { trigger_source }
    let(:fetched_deps) { ['here/is/a/path/to/object.sql', 'some/path/to/another.sql'] }

    it 'fetches depends_on directives' do
      dirs = subject.fetch_directives
      expect(dirs[:depends_on].sort).to eq(fetched_deps.sort)
    end
  end

  context 'when reused across load calls' do
    let(:parser) { described_class.new }

    it 'returns object_name from the most recently loaded source' do
      parser.load(function_source('first_func')).fetch_object_name

      expect(parser.load(function_source('second_func')).fetch_object_name).to eq('second_func')
    end

    it 'returns definitions from the most recently loaded source' do
      parser.load(function_source('first_func')).fetch_definitions

      expect(parser.load(function_source('second_func')).fetch_definitions)
        .to eq([build_definition(:function, 'second_func')])
    end

    it 'returns directives from the most recently loaded source' do
      parser.load("--!depends_on dep_a\nSELECT 1;").fetch_directives

      expect(parser.load("--!depends_on dep_b\nSELECT 1;").fetch_directives[:depends_on]).to eq(['dep_b'])
    end
  end

  context 'with a supported create query' do
    let(:source) { function_source }

    it 'fetches the parsed object name' do
      expect(subject.fetch_object_name).to eq('some_func_name')
    end
  end

  context 'with no create query' do
    let(:source) { no_create_source }

    it 'fetches nil as object_name when it is impossible' do
      expect(subject.fetch_object_name).to be_nil
    end

    it 'reaches nil through the controlled UnknownObjectTypeError path' do
      expect { PgObjects::ParsedObjectFactory.create_object(PgQuery.parse(source)) }
        .to raise_error(PgObjects::UnknownObjectTypeError)
    end
  end

  context 'with invalid SQL syntax' do
    let(:source) { 'THIS IS NOT VALID SQL ;;;' }

    it 'fetches nil as object_name via the rescued ParseError' do
      expect(subject.fetch_object_name).to be_nil
    end
  end

  context 'when a NoMethodError occurs while resolving the object' do
    subject(:parser) { described_class.new(parsed_object_factory: factory).load(table_source) }

    let(:factory) { class_double(PgObjects::ParsedObjectFactory) }

    before do
      allow(factory).to receive(:create_object).and_raise(NoMethodError, 'undefined method')
      allow(factory).to receive(:recognize).and_raise(NoMethodError, 'undefined method')
    end

    it 'no longer swallows the NoMethodError' do
      expect { parser.fetch_object_name }.to raise_error(NoMethodError, 'undefined method')
    end

    it 'does not swallow the NoMethodError when fetching the kind' do
      expect { parser.fetch_object_kind }.to raise_error(NoMethodError, 'undefined method')
    end

    it 'does not swallow the NoMethodError when fetching references' do
      expect { parser.fetch_references }.to raise_error(NoMethodError, 'undefined method')
    end

    it 'does not swallow the NoMethodError when fetching definitions' do
      expect { parser.fetch_definitions }.to raise_error(NoMethodError, 'undefined method')
    end
  end

  context 'when fetching references and kind' do
    subject(:parser) { described_class.new(parsed_object_factory: factory).load(table_source) }

    let(:factory) { class_double(PgObjects::ParsedObjectFactory) }
    let(:reference) { PgObjects::ParsedObject::Reference.new(kind: :function, name: 'f') }
    let(:parsed_object) do
      instance_double(
        PgObjects::ParsedObject::Base, references: [reference], kind: :relation, name: 't', qualified_name: 't', shell_type?: false
      )
    end

    before { allow(factory).to receive_messages(create_object: parsed_object, recognize: parsed_object) }

    it 'fetches references from the parsed object' do
      expect(parser.fetch_references).to eq([reference])
    end

    it 'fetches the kind from the parsed object' do
      expect(parser.fetch_object_kind).to eq(:relation)
    end

    it 'recognizes each statement once for references and definitions together' do
      parser.fetch_references
      parser.fetch_definitions

      expect(factory).to have_received(:recognize).once
    end
  end

  it 'fetches the definition of a shell type as a shell' do
    expect(described_class.new.load('CREATE TYPE b;').fetch_definitions).to eq([build_definition(:type, 'b', shell: true)])
  end

  it 'fetches both the shell and the full definition of a type declared and defined in one file' do
    source = "CREATE TYPE b;\nCREATE TYPE b (INPUT = b_in, OUTPUT = b_out);\n"

    expect(described_class.new.load(source).fetch_definitions)
      .to eq([build_definition(:type, 'b', shell: true), build_definition(:type, 'b')])
  end

  it 'fetches the kind of a supported object' do
    expect(described_class.new.load(function_source).fetch_object_kind).to eq(:function)
  end

  it 'fetches no references by default for a supported object' do
    expect(described_class.new.load(function_source).fetch_references).to eq([])
  end

  it 'fetches no references when there is no create query' do
    expect(described_class.new.load(no_create_source).fetch_references).to eq([])
  end

  it 'fetches no references when the SQL cannot be parsed' do
    expect(described_class.new.load('THIS IS NOT VALID SQL ;;;').fetch_references).to eq([])
  end

  it 'fetches nil kind when there is no create query' do
    expect(described_class.new.load(no_create_source).fetch_object_kind).to be_nil
  end

  it 'fetches nil kind when the SQL cannot be parsed' do
    expect(described_class.new.load('THIS IS NOT VALID SQL ;;;').fetch_object_kind).to be_nil
  end

  context 'with a multi-statement source' do
    let(:source) do
      <<~SQL
        CREATE TABLE t (id int, parent_id int);
        CREATE INDEX t_idx ON t (id);
        CREATE FUNCTION app.f(i int) RETURNS int LANGUAGE sql RETURN i;
        CREATE VIEW v AS SELECT app.f(id) FROM t JOIN parents USING (id);
        ALTER TABLE t ADD CONSTRAINT t_fk FOREIGN KEY (parent_id) REFERENCES grandparents (id);
        GRANT SELECT ON v TO PUBLIC;
      SQL
    end

    it 'fetches the object name from the first statement' do
      expect(subject.fetch_object_name).to eq('t')
    end

    it 'fetches the object kind from the first statement' do
      expect(subject.fetch_object_kind).to eq(:relation)
    end

    it 'fetches the references of every statement, each once' do
      expect(subject.fetch_references).to eq(
        [
          build_reference(:relation, 't'),
          build_reference(:function, 'app.f'),
          build_reference(:relation, 'parents'),
          build_reference(:relation, 'grandparents'),
          build_reference(:relation, 'v')
        ]
      )
    end

    it 'fetches a definition for every statement that defines a known object' do
      expect(subject.fetch_definitions).to eq(
        [
          build_definition(:relation, 't'),
          build_definition(nil, 't_idx'),
          build_definition(:function, 'f', 'app.f'),
          build_definition(:relation, 'v')
        ]
      )
    end
  end

  context 'with an unknown first statement followed by known objects' do
    let(:source) do
      <<~SQL
        SET search_path TO public;
        CREATE FUNCTION f() RETURNS int LANGUAGE sql RETURN 1;
        INSERT INTO settings SELECT f();
      SQL
    end

    it 'fetches no object name' do
      expect(subject.fetch_object_name).to be_nil
    end

    it 'fetches the definitions of the later statements' do
      expect(subject.fetch_definitions).to eq([build_definition(:function, 'f')])
    end

    it 'fetches the references of every statement' do
      expect(subject.fetch_references).to eq([build_reference(:relation, 'settings'), build_reference(:function, 'f')])
    end
  end

  context 'with a source of comments only' do
    let(:source) { "-- nothing to create yet\n" }

    it 'fetches no object name' do
      expect(subject.fetch_object_name).to be_nil
    end

    it 'fetches no qualified object name' do
      expect(subject.fetch_qualified_object_name).to be_nil
    end

    it 'fetches no kind' do
      expect(subject.fetch_object_kind).to be_nil
    end

    it 'fetches no references or definitions', :aggregate_failures do
      expect(subject.fetch_references).to eq([])
      expect(subject.fetch_definitions).to eq([])
    end
  end

  it 'fetches the definition of a table created from a query' do
    expect(described_class.new.load('CREATE TABLE app.t2 AS SELECT * FROM t1;').fetch_definitions)
      .to eq([build_definition(:relation, 't2', 'app.t2')])
  end

  it 'fetches the targets of trailing statements that name them without a RangeVar' do
    source = <<~SQL
      CREATE TABLE t (id integer);
      GRANT EXECUTE ON FUNCTION f(integer) TO PUBLIC;
      ALTER FUNCTION g() OWNER TO CURRENT_USER;
      COMMENT ON TABLE x IS 'x';
      COMMENT ON COLUMN y.id IS 'id';
    SQL

    expect(described_class.new.load(source).fetch_references).to eq(
      [build_reference(:function, 'f'), build_reference(:function, 'g'), build_reference(:relation, 'x'), build_reference(:relation, 'y')]
    )
  end

  it 'fetches no definitions when no statement defines a known object' do
    expect(described_class.new.load(no_create_source).fetch_definitions).to eq([])
  end

  it 'fetches no definitions when the SQL cannot be parsed' do
    expect(described_class.new.load('THIS IS NOT VALID SQL ;;;').fetch_definitions).to eq([])
  end

  describe 'depends_on edge cases' do
    subject(:deps) { described_class.new.load(source).fetch_directives[:depends_on] }

    context 'with a --! prefixed directive' do
      let(:source) { "--!depends_on foo\nSELECT 1;" }

      it { should eq(['foo']) }
    end

    context 'with a #! prefixed directive' do
      let(:source) { "#!depends_on foo\nSELECT 1;" }

      it 'parses the #! prefix' do
        expect(deps).to eq(['foo'])
      end
    end

    context 'with extra spaces around the dependency name' do
      let(:source) { "--!depends_on     foo\nSELECT 1;" }

      it { should eq(['foo']) }
    end

    context 'with a tab between the directive and the dependency' do
      let(:source) { "--!depends_on\tfoo\nSELECT 1;" }

      it { should eq(['foo']) }
    end

    context 'with trailing whitespace after the dependency' do
      let(:source) { "--!depends_on foo   \nSELECT 1;" }

      it { should eq(['foo']) }
    end

    context 'with a leading-indented directive' do
      let(:source) { "   --!depends_on foo\nSELECT 1;" }

      it 'is not parsed because the prefix must start the line' do
        expect(deps).to eq([])
      end
    end

    context 'with a directive in the middle of the file' do
      let(:source) { "SELECT 1;\n--!depends_on foo\nSELECT 2;" }

      it 'parses directives located anywhere in the file' do
        expect(deps).to eq(['foo'])
      end
    end

    context 'with a header-only directive' do
      let(:source) { "--!depends_on foo\nSELECT 1;\nSELECT 2;" }

      it { should eq(['foo']) }
    end

    context 'with no directives' do
      let(:source) { "SELECT 1;\nSELECT 2;" }

      it 'returns an empty array' do
        expect(deps).to eq([])
      end
    end

    context 'with multiple distinct dependencies' do
      let(:source) { "--!depends_on foo\n--!depends_on bar\nSELECT 1;" }

      it { should eq(%w[foo bar]) }
    end

    context 'with comma-separated dependencies on one line' do
      let(:source) { "--!depends_on foo, bar, baz\nSELECT 1;" }

      it { should eq(%w[foo bar baz]) }
    end

    context 'with comma-separated dependencies and irregular whitespace' do
      let(:source) { "--!depends_on  foo ,bar,   baz\nSELECT 1;" }

      it { should eq(%w[foo bar baz]) }
    end

    context 'with both comma-separated and multi-line directives' do
      let(:source) { "--!depends_on foo, bar\n--!depends_on baz\nSELECT 1;" }

      it { should eq(%w[foo bar baz]) }
    end

    context 'with a trailing comma' do
      let(:source) { "--!depends_on foo, bar,\nSELECT 1;" }

      it 'ignores the empty trailing entry' do
        expect(deps).to eq(%w[foo bar])
      end
    end

    context 'with a leading comma' do
      let(:source) { "--!depends_on ,foo, bar\nSELECT 1;" }

      it 'ignores the empty leading entry' do
        expect(deps).to eq(%w[foo bar])
      end
    end

    context 'with duplicate dependencies' do
      let(:source) { "--!depends_on foo\n--!depends_on foo\nSELECT 1;" }

      it 'preserves duplicates' do
        expect(deps).to eq(%w[foo foo])
      end
    end

    context 'with an unknown directive' do
      let(:source) { "--!something_else whatever\nSELECT 1;" }

      it 'is ignored' do
        expect(deps).to eq([])
      end
    end

    context 'with a depends_on directive that has no dependency name' do
      let(:source) { "--!depends_on\nSELECT 1;" }

      it 'is ignored' do
        expect(deps).to eq([])
      end
    end

    context 'with ignore_dependency and no_auto_dependencies directives' do
      let(:source) { "--!depends_on foo\n--!ignore_dependency bar\n--!no_auto_dependencies\nSELECT 1;" }

      it 'collects only the depends_on names' do
        expect(deps).to eq(['foo'])
      end
    end
  end

  it 'fetches every directive kind', :aggregate_failures do
    directives = described_class.new.load("--!depends_on a\n#!ignore_dependency b\n--!no_auto_dependencies\nSELECT 1;")
                                .fetch_directives

    expect(directives).to eq(depends_on: ['a'], ignore_dependency: ['b'], no_auto_dependencies: true)
  end

  it 'fetches empty directives from a source without any' do
    expect(described_class.new.load('SELECT 1;').fetch_directives)
      .to eq(depends_on: [], ignore_dependency: [], no_auto_dependencies: false)
  end

  describe 'ignore_dependency directives' do
    subject(:ignored) { described_class.new.load(source).fetch_directives[:ignore_dependency] }

    where(:case_name, :source, :expected) do
      'a --! prefix'                      | "--!ignore_dependency foo\nSELECT 1;"                           | %w[foo]
      'a #! prefix'                       | "#!ignore_dependency foo\nSELECT 1;"                            | %w[foo]
      'a tab before the name'             | "--!ignore_dependency\tfoo\nSELECT 1;"                          | %w[foo]
      'comma-separated names'             | "--!ignore_dependency foo, bar,baz\nSELECT 1;"                  | %w[foo bar baz]
      'whitespace-separated names'        | "--!ignore_dependency foo bar\nSELECT 1;"                       | %w[foo bar]
      'leading and trailing commas'       | "--!ignore_dependency ,foo, bar,  \nSELECT 1;"                  | %w[foo bar]
      'repeated directives'               | "--!ignore_dependency foo\nSELECT 1;\n--!ignore_dependency bar" | %w[foo bar]
      'qualified names and paths'         | "--!ignore_dependency app.foo, views/bar.sql\nSELECT 1;"        | %w[app.foo views/bar.sql]
      'a leading-indented directive'      | "  --!ignore_dependency foo\nSELECT 1;"                         | []
      'a directive with no name'          | "--!ignore_dependency\nSELECT 1;"                               | []
      'a longer directive name'           | "--!ignore_dependency_x foo\nSELECT 1;"                         | []
      'a depends_on directive only'       | "--!depends_on foo\nSELECT 1;"                                  | []
    end

    with_them do
      it 'collects the names to ignore' do
        expect(ignored).to eq(expected)
      end
    end
  end

  describe 'no_auto_dependencies directive' do
    subject(:disabled) { described_class.new.load(source).fetch_directives[:no_auto_dependencies] }

    where(:case_name, :source, :expected) do
      'a --! prefix'                  | "--!no_auto_dependencies\nSELECT 1;"                   | true
      'a #! prefix'                   | "#!no_auto_dependencies\nSELECT 1;"                    | true
      'trailing whitespace'           | "--!no_auto_dependencies  \nSELECT 1;"                 | true
      'a trailing note'               | "--!no_auto_dependencies order is manual\nSELECT 1;"   | true
      'the last line without newline' | "SELECT 1;\n--!no_auto_dependencies"                   | true
      'a repeated directive'          | "--!no_auto_dependencies\n--!no_auto_dependencies\n"   | true
      'no directive'                  | "SELECT 1;\n"                                          | false
      'a leading-indented directive'  | " --!no_auto_dependencies\nSELECT 1;"                  | false
      'a longer directive name'       | "--!no_auto_dependencies_foo\nSELECT 1;"               | false
      'a directive glued to text'     | "--!no_auto_dependenciesfoo\nSELECT 1;"                | false
      'the directive in mid-line'     | "SELECT 1; --!no_auto_dependencies\n"                  | false
    end

    with_them do
      it 'tells whether detection is disabled' do
        expect(disabled).to be(expected)
      end
    end
  end
end
