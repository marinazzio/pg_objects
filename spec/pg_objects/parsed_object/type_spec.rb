# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Type do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with attributes of custom types' do
    let(:stmt) { parse_statement('CREATE TYPE app.pair AS (status app.status, tags tag[], note text, n integer)') }

    it 'references the attribute types, not itself' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.status'), build_reference(:type, 'tag'), build_reference(:type, 'text')
      )
    end
  end

  it 'references no managed object with attributes of built-in types only' do
    expect(subject.references).to contain_exactly(build_reference(:type, 'text'))
  end
end
