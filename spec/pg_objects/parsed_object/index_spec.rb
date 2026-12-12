# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Index do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with expressions and a predicate' do
    let(:stmt) { parse_statement('CREATE INDEX idx ON app.users (app.norm(email), lower(name)) WHERE is_active(status)') }

    it 'references the indexed relation and the functions of expressions and predicate' do
      expect(subject.references).to eq(
        [
          build_reference(:relation, 'app.users'), build_reference(:function, 'app.norm'),
          build_reference(:function, 'lower'), build_reference(:function, 'is_active')
        ]
      )
    end
  end

  it 'references the indexed relation of a plain index' do
    expect(subject.references).to eq([build_reference(:relation, 'some_table')])
  end
end
