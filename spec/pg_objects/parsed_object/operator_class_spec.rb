# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::OperatorClass do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with operators, support functions and a storage type' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE OPERATOR CLASS app.t_ops DEFAULT FOR TYPE app.t USING btree FAMILY app.t_fam AS
          OPERATOR 1 < (app.t, app.t), OPERATOR 2 app.<=,
          FUNCTION 1 app.t_cmp(app.t, other_t), FUNCTION 2 (app.t, app.t) t_sort,
          STORAGE app.t_key
      SQL
    end

    it 'references the indexed type, the operators, the support functions and their types' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.t'), build_reference(:operator, '<'), build_reference(:operator, 'app.<='),
        build_reference(:function, 'app.t_cmp'), build_reference(:type, 'other_t'),
        build_reference(:function, 't_sort'), build_reference(:type, 'app.t_key')
      )
    end
  end

  context 'with items that do not repeat the indexed type' do
    let(:stmt) { parse_statement('CREATE OPERATOR CLASS c FOR TYPE app.t USING hash AS OPERATOR 1 =') }

    it 'references the indexed type and the operator' do
      expect(subject.references).to eq([build_reference(:type, 'app.t'), build_reference(:operator, '=')])
    end
  end

  it 'references the indexed type, the operator, the support function and its argument types' do
    expect(subject.references).to contain_exactly(
      build_reference(:type, '_int4'), build_reference(:operator, '&&'), build_reference(:function, 'g_int_consistent'),
      build_reference(:type, 'internal'), build_reference(:type, 'oid')
    )
  end
end
