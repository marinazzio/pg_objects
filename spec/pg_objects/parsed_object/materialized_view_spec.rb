# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::MaterializedView do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a query referencing other objects' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE MATERIALIZED VIEW app.mv AS
          WITH recent AS (SELECT * FROM app.orders)
          SELECT calc(r.total) FROM recent r JOIN app.v ON true
      SQL
    end

    it 'references relations and functions of the query, excluding the view itself and CTE names' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'calc'), build_reference(:relation, 'app.v'), build_reference(:relation, 'app.orders')
      )
    end
  end
end
