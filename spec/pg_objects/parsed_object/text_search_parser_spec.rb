# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::TextSearchParser do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a schema-qualified function and a headline function' do
    let(:stmt) do
      parse_statement('CREATE TEXT SEARCH PARSER p (START = app.s, GETTOKEN = g, END = e, LEXTYPES = l, HEADLINE = h)')
    end

    it 'references every support function' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'app.s'), build_reference(:function, 'g'), build_reference(:function, 'e'),
        build_reference(:function, 'l'), build_reference(:function, 'h')
      )
    end
  end

  it 'references the support functions' do
    expect(subject.references).to contain_exactly(
      build_reference(:function, 'start_function'), build_reference(:function, 'gettoken_function'),
      build_reference(:function, 'end_function'), build_reference(:function, 'lextypes_function')
    )
  end
end
