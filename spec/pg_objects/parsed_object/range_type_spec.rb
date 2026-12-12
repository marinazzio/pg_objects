# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::RangeType do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a custom subtype and support functions' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE TYPE app.r AS RANGE (
          subtype = app.my_num, subtype_diff = app.my_num_diff, canonical = my_num_canon,
          subtype_opclass = my_num_ops, collation = c
        )
      SQL
    end

    it 'references the subtype and the subtype_diff and canonical functions' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.my_num'), build_reference(:function, 'app.my_num_diff'),
        build_reference(:function, 'my_num_canon')
      )
    end
  end

  it 'references only the built-in subtype, which no managed object can match' do
    expect(subject.references).to eq([build_reference(:type, 'float8')])
  end
end
