# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Policy do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with USING and WITH CHECK expressions and roles' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE POLICY p ON app.accounts FOR ALL TO app_user, PUBLIC
          USING (owner = app.current_owner() AND EXISTS (SELECT 1 FROM app.members m WHERE m.id = owner))
          WITH CHECK (app.can_write(owner))
      SQL
    end

    it 'references the relation and what the expressions use, but not the roles' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.accounts'), build_reference(:function, 'app.current_owner'),
        build_reference(:relation, 'app.members'), build_reference(:function, 'app.can_write')
      )
    end
  end

  it 'references the relation' do
    expect(subject.references).to eq([build_reference(:relation, 'some_table')])
  end
end
