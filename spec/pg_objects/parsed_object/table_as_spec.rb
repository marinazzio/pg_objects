# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::TableAs do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  it 'raises MalformedStatementError for the schema of a malformed statement' do
    expect { described_class.new(parse_statement('SELECT 1;')).qualified_name }
      .to raise_error(PgObjects::MalformedStatementError, /#{described_class}/)
  end

  context 'with a query referencing other objects' do
    let(:stmt) { parse_statement('CREATE TABLE app.t2 AS SELECT calc(id) FROM app.t1') }

    it 'references relations and functions of the query, excluding the table itself' do
      expect(subject.references).to eq([build_reference(:function, 'calc'), build_reference(:relation, 'app.t1')])
    end

    it 'has a schema-qualified name' do
      expect(subject.qualified_name).to eq('app.t2')
    end
  end
end
