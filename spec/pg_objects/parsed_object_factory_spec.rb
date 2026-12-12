# frozen_string_literal: true

RSpec.describe PgObjects::ParsedObjectFactory do
  using RSpec::Parameterized::TableSyntax

  subject { described_class.create_object(parsed_query) }

  let(:parsed_query) { PgQuery.parse(source) }

  context 'with different kinds of sources' do
    where(:source, :expected_class) do
      aggregate_source            | PgObjects::ParsedObject::Aggregate
      base_type_source            | PgObjects::ParsedObject::BaseType
      'CREATE TYPE shell_type;'   | PgObjects::ParsedObject::BaseType
      conversion_source           | PgObjects::ParsedObject::Conversion
      domain_source               | PgObjects::ParsedObject::Domain
      enum_type_source            | PgObjects::ParsedObject::EnumType
      event_trigger_source        | PgObjects::ParsedObject::EventTrigger
      extension_source            | PgObjects::ParsedObject::Extension
      function_source             | PgObjects::ParsedObject::Function
      index_source                | PgObjects::ParsedObject::Index
      materialized_view_source    | PgObjects::ParsedObject::MaterializedView
      operator_class_source       | PgObjects::ParsedObject::OperatorClass
      operator_source             | PgObjects::ParsedObject::Operator
      policy_source               | PgObjects::ParsedObject::Policy
      range_type_source           | PgObjects::ParsedObject::RangeType
      rule_source                 | PgObjects::ParsedObject::Rule
      sequence_source             | PgObjects::ParsedObject::Sequence
      table_source                | PgObjects::ParsedObject::Table
      table_as_source             | PgObjects::ParsedObject::TableAs
      text_search_parser_source   | PgObjects::ParsedObject::TextSearchParser
      text_search_template_source | PgObjects::ParsedObject::TextSearchTemplate
      trigger_source              | PgObjects::ParsedObject::Trigger
      type_source                 | PgObjects::ParsedObject::Type
      view_source                 | PgObjects::ParsedObject::View
    end

    with_them do
      it "returns #{params[:expected_class]} object" do
        expect(subject).to be_an_instance_of(expected_class)
      end
    end
  end

  context 'with an unsupported statement type' do
    where(:source, :stmt_type) do
      no_create_source     | 'select_stmt'
      'CREATE SCHEMA foo;' | 'create_schema_stmt'
      'CREATE ROLE bar;'   | 'create_role_stmt'
    end

    with_them do
      it 'raises UnknownObjectTypeError identifying the statement type' do
        expect { subject }.to raise_error(PgObjects::UnknownObjectTypeError, "unknown object type: #{stmt_type}")
      end
    end
  end

  it 'detects the object from the first statement of a multi-statement source' do
    source = "#{table_source('t')};\n#{function_source('f')}"

    expect(described_class.create_object(PgQuery.parse(source)).name).to eq('t')
  end

  it 'recognizes a single statement node as its parsed object', :aggregate_failures do
    recognized = described_class.recognize(parse_statement(view_source('v')))

    expect(recognized).to be_an_instance_of(PgObjects::ParsedObject::View)
    expect(recognized.name).to eq('v')
  end

  it 'recognizes a define statement node by its kind' do
    expect(described_class.recognize(parse_statement(aggregate_source)))
      .to be_an_instance_of(PgObjects::ParsedObject::Aggregate)
  end

  it 'recognizes a materialized view node' do
    expect(described_class.recognize(parse_statement(materialized_view_source)))
      .to be_an_instance_of(PgObjects::ParsedObject::MaterializedView)
  end

  it 'recognizes nothing in a statement node that defines no known object' do
    expect(described_class.recognize(parse_statement('ALTER TABLE t ADD COLUMN c int;'))).to be_nil
  end

  it 'recognizes nothing in a define statement node of an unsupported kind' do
    expect(described_class.recognize(parse_statement("CREATE COLLATION german (locale = 'de_DE');"))).to be_nil
  end

  it 'recognizes a CREATE TABLE AS node as a table' do
    expect(described_class.recognize(parse_statement(table_as_source)))
      .to be_an_instance_of(PgObjects::ParsedObject::TableAs)
  end

  it 'raises UnknownObjectTypeError for a parsed query without statements' do
    expect { described_class.create_object(PgQuery.parse("-- only a comment\n")) }
      .to raise_error(PgObjects::UnknownObjectTypeError, 'no statement defines an object')
  end

  context 'with thread safety' do
    let(:table_query) { PgQuery.parse(table_source) }
    let(:function_query) { PgQuery.parse(function_source) }

    it 'creates the correct class for each concurrently parsed query without stomping shared state' do
      threads = [
        Thread.new { 100.times.map { described_class.create_object(table_query) }.last },
        Thread.new { 100.times.map { described_class.create_object(function_query) }.last }
      ]

      expect(threads.map(&:value)).to contain_exactly(
        an_instance_of(PgObjects::ParsedObject::Table),
        an_instance_of(PgObjects::ParsedObject::Function)
      )
    end
  end
end
