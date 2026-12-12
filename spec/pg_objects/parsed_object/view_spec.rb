# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::View do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a query referencing other objects' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE VIEW app.v AS
          WITH recent AS (SELECT * FROM app.orders)
          SELECT calc(r.total), app.fmt(c.name) FROM recent r JOIN customers c ON c.id = r.customer_id
      SQL
    end

    it 'references relations and functions of the query, excluding the view itself and CTE names' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'calc'), build_reference(:function, 'app.fmt'),
        build_reference(:relation, 'customers'), build_reference(:relation, 'app.orders')
      )
    end
  end

  context 'with a query on itself' do
    let(:stmt) { parse_statement('CREATE RECURSIVE VIEW nums (n) AS SELECT 1 UNION ALL SELECT n + 1 FROM nums WHERE n < 5') }

    it 'does not reference itself' do
      expect(subject.references).to eq([])
    end
  end
end
