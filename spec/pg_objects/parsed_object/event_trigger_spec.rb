# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::EventTrigger do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a schema-qualified function and a WHEN filter' do
    let(:stmt) do
      parse_statement("CREATE EVENT TRIGGER e ON ddl_command_end WHEN TAG IN ('CREATE TABLE') EXECUTE FUNCTION app.log_ddl()")
    end

    it 'references the trigger function only' do
      expect(subject.references).to eq([build_reference(:function, 'app.log_ddl')])
    end
  end

  it 'references the trigger function' do
    expect(subject.references).to eq([build_reference(:function, 'abort_any_command')])
  end
end
