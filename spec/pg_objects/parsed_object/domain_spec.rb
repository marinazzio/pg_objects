# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Domain do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a custom base type and functions in DEFAULT and CHECK' do
    let(:stmt) do
      parse_statement('CREATE DOMAIN app.d AS app.my_type[] DEFAULT dflt() CHECK (is_ok(VALUE)) CHECK (VALUE <> app.zero())')
    end

    it 'references the element type of the base type and the functions of the constraints' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.my_type'), build_reference(:function, 'dflt'),
        build_reference(:function, 'is_ok'), build_reference(:function, 'app.zero')
      )
    end
  end

  it 'references nothing over a built-in type' do
    expect(subject.references).to eq([])
  end
end
