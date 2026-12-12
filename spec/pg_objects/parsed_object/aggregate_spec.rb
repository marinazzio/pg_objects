# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Aggregate do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with every support function and state type' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE AGGREGATE app.a (app.t, int ORDER BY other_t) (
          SFUNC = app.sf, STYPE = app.st, FINALFUNC = ff, COMBINEFUNC = cf, SERIALFUNC = sf_ser,
          DESERIALFUNC = sf_deser, MSFUNC = msf, MINVFUNC = minvf, MSTYPE = mst, MFINALFUNC = mff,
          INITCOND = 'init_t', MINITCOND = '0', SORTOP = OPERATOR(app.<), PARALLEL = SAFE
        )
      SQL
    end

    it 'references the support functions, the state, argument and direct argument types and the sort operator' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.t'), build_reference(:type, 'other_t'),
        build_reference(:function, 'app.sf'), build_reference(:type, 'app.st'), build_reference(:function, 'ff'),
        build_reference(:function, 'cf'), build_reference(:function, 'sf_ser'), build_reference(:function, 'sf_deser'),
        build_reference(:function, 'msf'), build_reference(:function, 'minvf'), build_reference(:type, 'mst'),
        build_reference(:function, 'mff'), build_reference(:operator, 'app.<')
      )
    end
  end

  context 'with the old-style syntax' do
    let(:stmt) { parse_statement("CREATE AGGREGATE a (BASETYPE = app.t, SFUNC = f, STYPE = s, INITCOND = '0', SORTOP = <)") }

    it 'references the base type, the state function and type and the sort operator' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.t'), build_reference(:function, 'f'), build_reference(:type, 's'),
        build_reference(:operator, '<')
      )
    end
  end

  context 'with a star argument and built-in types' do
    let(:stmt) { parse_statement('CREATE AGGREGATE a (*) (SFUNC = f, STYPE = int8)') }

    it 'references only the state function and the unqualified built-in type' do
      expect(subject.references).to contain_exactly(build_reference(:function, 'f'), build_reference(:type, 'int8'))
    end
  end

  it 'references the argument and state type once and the state function' do
    expect(subject.references).to eq([build_reference(:type, 'jsonb'), build_reference(:function, 'dont_care_about_name')])
  end
end
