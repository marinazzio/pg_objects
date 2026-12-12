# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Rule do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with a WHERE condition and several actions' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE RULE r AS ON INSERT TO app.accounts WHERE NEW.balance > app.limit_for(NEW.id) DO INSTEAD (
          INSERT INTO app.audit VALUES (NEW.id, app.now_utc());
          UPDATE counters SET n = n + 1 FROM app.stats WHERE counters.id = app.stats.id;
          SELECT new(1), old(2) FROM new, old, app.new
        )
      SQL
    end

    it 'references the relation and what the condition and actions use, but not the NEW and OLD relations' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.accounts'), build_reference(:function, 'app.limit_for'),
        build_reference(:relation, 'app.audit'), build_reference(:function, 'app.now_utc'),
        build_reference(:relation, 'counters'), build_reference(:relation, 'app.stats'),
        build_reference(:relation, 'app.new'), build_reference(:function, 'new'), build_reference(:function, 'old')
      )
    end
  end

  context 'with DO INSTEAD NOTHING' do
    let(:stmt) { parse_statement('CREATE RULE r AS ON DELETE TO app.accounts DO INSTEAD NOTHING') }

    it 'references the relation only' do
      expect(subject.references).to eq([build_reference(:relation, 'app.accounts')])
    end
  end

  it 'references the relation' do
    expect(subject.references).to eq([build_reference(:relation, 'some_table')])
  end
end
