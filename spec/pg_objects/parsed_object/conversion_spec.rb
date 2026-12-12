# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Conversion do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a schema-qualified function' do
    let(:stmt) { parse_statement("CREATE CONVERSION c FOR 'UTF8' TO 'LATIN1' FROM app.utf8_to_latin1") }

    it 'references the conversion function' do
      expect(subject.references).to eq([build_reference(:function, 'app.utf8_to_latin1')])
    end
  end

  it 'references the conversion function' do
    expect(subject.references).to eq([build_reference(:function, 'myfunc')])
  end
end
