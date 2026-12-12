# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Operator do
  include DbObjectHelpers

  include_context 'with parsed object context'

  let(:object_name) { '+-*/<>=~!@#%^&|`'.chars.sample }

  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with argument types, estimators and paired operators' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE OPERATOR app.=== (
          FUNCTION = app.t_eq, LEFTARG = app.t, RIGHTARG = other_t[], RESTRICT = app.t_sel, JOIN = t_joinsel,
          COMMUTATOR = ===, NEGATOR = OPERATOR(app.!==), HASHES, MERGES
        )
      SQL
    end

    it 'references the function, the argument types and the estimators but not the commutator or negator' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'app.t_eq'), build_reference(:type, 'app.t'), build_reference(:type, 'other_t'),
        build_reference(:function, 'app.t_sel'), build_reference(:function, 't_joinsel')
      )
    end
  end

  context 'with the same type on both sides' do
    let(:stmt) { parse_statement('CREATE OPERATOR ~~~ (FUNCTION = t_match, LEFTARG = t, RIGHTARG = t)') }

    it 'references the shared argument type once' do
      expect(subject.references).to eq([build_reference(:function, 't_match'), build_reference(:type, 't')])
    end
  end

  context 'with PROCEDURE and a built-in argument type' do
    let(:stmt) { parse_statement('CREATE OPERATOR !!! (PROCEDURE = fact, RIGHTARG = bigint)') }

    it 'references the procedure only' do
      expect(subject.references).to eq([build_reference(:function, 'fact')])
    end
  end

  it 'references the function' do
    expect(subject.references).to eq([build_reference(:function, 'omg_wtf_func')])
  end
end
