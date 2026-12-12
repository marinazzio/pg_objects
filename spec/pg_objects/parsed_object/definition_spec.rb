# frozen_string_literal: true

RSpec.describe PgObjects::ParsedObject::Definition do
  it 'is built from the kind and names of a parsed object' do
    parsed_object = PgObjects::ParsedObject::Function.new(parse_statement(function_source('app.f')))

    expect(described_class.of(parsed_object)).to eq(described_class.new(kind: :function, name: 'f', qualified_name: 'app.f'))
  end

  it 'is built as a shell from a shell type' do
    parsed_object = PgObjects::ParsedObject::BaseType.new(parse_statement('CREATE TYPE b;'))

    expect(described_class.of(parsed_object)).to eq(described_class.new(kind: :type, name: 'b', qualified_name: 'b', shell: true))
  end

  it 'accepts kind, name and qualified name as positional arguments' do
    expect(described_class.new(:type, 'money', 'app.money'))
      .to eq(described_class.new(kind: :type, name: 'money', qualified_name: 'app.money'))
  end

  it 'is not a shell by default' do
    expect(described_class.new(kind: :type, name: 'b', qualified_name: 'b').shell).to be(false)
  end

  it 'differs from a shell of the same name' do
    expect(described_class.new(kind: :type, name: 'b', qualified_name: 'b'))
      .not_to eq(described_class.new(kind: :type, name: 'b', qualified_name: 'b', shell: true))
  end
end
