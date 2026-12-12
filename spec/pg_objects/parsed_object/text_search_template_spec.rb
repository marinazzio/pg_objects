# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::TextSearchTemplate do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with an init function' do
    let(:stmt) { parse_statement('CREATE TEXT SEARCH TEMPLATE t (INIT = app.t_init, LEXIZE = t_lexize)') }

    it 'references both support functions' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'app.t_init'), build_reference(:function, 't_lexize')
      )
    end
  end

  it 'references the lexize function' do
    expect(subject.references).to eq([build_reference(:function, 'lexize_function')])
  end
end
