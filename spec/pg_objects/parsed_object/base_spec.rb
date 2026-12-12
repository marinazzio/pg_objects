# frozen_string_literal: true

RSpec.describe PgObjects::ParsedObject::Base do
  using RSpec::Parameterized::TableSyntax

  subject(:base) { described_class.new(stmt) }

  let(:stmt) { PgQuery.parse('SELECT 1;').tree.stmts[0].stmt }

  describe '#name' do
    it 'raises NotImplementedError' do
      expect { base.name }.to raise_error(NotImplementedError)
    end
  end

  describe 'name extraction error handling' do
    let(:nil_deref_subclass) do
      Class.new(described_class) { def name = extract_name { nil.relname } }
    end

    let(:real_error_subclass) do
      Class.new(described_class) { def name = extract_name { 'a string'.no_such_method } }
    end

    it 'wraps a nil dereference in MalformedStatementError' do
      expect { nil_deref_subclass.new(stmt).name }.to raise_error(PgObjects::MalformedStatementError)
    end

    it 'propagates a NoMethodError not caused by a nil receiver' do
      expect { real_error_subclass.new(stmt).name }.to raise_error(NoMethodError, /no_such_method/)
    end
  end

  it 'has no references by default' do
    expect(base.references).to eq([])
  end

  it 'is not a shell type by default' do
    expect(base.shell_type?).to be(false)
  end

  it 'declares no kind' do
    expect(described_class.kind).to be_nil
  end

  it 'exposes the class kind on instances' do
    expect(PgObjects::ParsedObject::Table.new(stmt).kind).to eq(:relation)
  end

  kind_table = { # rubocop:disable RSpec/LeakyLocalVariable
    PgObjects::ParsedObject::Table => :relation,
    PgObjects::ParsedObject::View => :relation,
    PgObjects::ParsedObject::MaterializedView => :relation,
    PgObjects::ParsedObject::TableAs => :relation,
    PgObjects::ParsedObject::Sequence => :relation,
    PgObjects::ParsedObject::Function => :function,
    PgObjects::ParsedObject::Aggregate => :function,
    PgObjects::ParsedObject::Type => :type,
    PgObjects::ParsedObject::BaseType => :type,
    PgObjects::ParsedObject::Domain => :type,
    PgObjects::ParsedObject::EnumType => :type,
    PgObjects::ParsedObject::RangeType => :type,
    PgObjects::ParsedObject::Conversion => nil,
    PgObjects::ParsedObject::EventTrigger => nil,
    PgObjects::ParsedObject::Extension => nil,
    PgObjects::ParsedObject::Index => nil,
    PgObjects::ParsedObject::Operator => :operator,
    PgObjects::ParsedObject::OperatorClass => nil,
    PgObjects::ParsedObject::Policy => nil,
    PgObjects::ParsedObject::Rule => nil,
    PgObjects::ParsedObject::TextSearchParser => nil,
    PgObjects::ParsedObject::TextSearchTemplate => nil,
    PgObjects::ParsedObject::Trigger => nil
  }.freeze

  where(:klass, :kind) { kind_table.to_a }

  with_them do
    it 'declares the kind used to resolve references' do
      expect(klass.kind).to eq(kind)
    end
  end

  it 'covers every parsed object class in the kind table' do
    expect(described_class.subclasses.select(&:name)).to match_array(kind_table.keys)
  end
end
