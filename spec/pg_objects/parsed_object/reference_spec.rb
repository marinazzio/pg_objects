# frozen_string_literal: true

RSpec.describe PgObjects::ParsedObject::Reference do
  using RSpec::Parameterized::TableSyntax

  where(:kind) do
    %i[relation function type operator]
  end

  with_them do
    it 'accepts a supported kind' do
      expect(described_class.new(kind:, name: 'foo').kind).to eq(kind)
    end
  end

  it 'keeps the name' do
    expect(described_class.new(kind: :relation, name: 's.foo').name).to eq('s.foo')
  end

  it 'accepts kind and name as positional arguments', :aggregate_failures do
    reference = described_class.new(:relation, 'foo')

    expect(reference.kind).to eq(:relation)
    expect(reference.name).to eq('foo')
  end

  it 'rejects an unknown kind' do
    expect { described_class.new(kind: :index, name: 'foo') }.to raise_error(ArgumentError, 'unknown reference kind: :index')
  end

  it 'is equal to another reference with the same kind and name' do
    expect(described_class.new(kind: :type, name: 'foo')).to eq(described_class.build(:type, 'foo'))
  end

  it 'differs from a reference of another kind with the same name' do
    expect(described_class.new(kind: :type, name: 'foo')).not_to eq(described_class.new(kind: :function, name: 'foo'))
  end

  it 'does not accept a shell type by default' do
    expect(described_class.new(kind: :type, name: 'foo').accepts_shell).to be(false)
  end

  it 'keeps the accepts_shell flag' do
    expect(described_class.new(kind: :type, name: 'foo', accepts_shell: true).accepts_shell).to be(true)
  end

  it 'differs from a reference that accepts a shell type' do
    expect(described_class.new(kind: :type, name: 'foo')).not_to eq(described_class.new(kind: :type, name: 'foo', accepts_shell: true))
  end

  it 'builds an unqualified name when no schema is given' do
    expect(described_class.build(:function, 'foo').name).to eq('foo')
  end

  it 'builds an unqualified name when the schema is empty' do
    expect(described_class.build(:function, 'foo', schema: '').name).to eq('foo')
  end

  it 'builds a schema-qualified name when a schema is given', :aggregate_failures do
    reference = described_class.build(:relation, 'foo', schema: 'app')

    expect(reference.name).to eq('app.foo')
    expect(reference.kind).to eq(:relation)
  end
end
