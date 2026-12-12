# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Trigger do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with EXECUTE FUNCTION and a WHEN condition' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE TRIGGER trg BEFORE UPDATE ON app.accounts FOR EACH ROW
          WHEN (app.changed(OLD.balance, NEW.balance)) EXECUTE FUNCTION app.audit_fn()
      SQL
    end

    it 'references the relation, the trigger function and the functions of the WHEN condition' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.accounts'), build_reference(:function, 'app.audit_fn'),
        build_reference(:function, 'app.changed')
      )
    end
  end

  context 'with a constraint trigger on a referenced table' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE CONSTRAINT TRIGGER trg AFTER DELETE ON orders FROM customers FOR EACH ROW EXECUTE FUNCTION check_fn()
      SQL
    end

    it 'references both relations and the trigger function' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'orders'), build_reference(:relation, 'customers'), build_reference(:function, 'check_fn')
      )
    end
  end

  it 'references the relation and the EXECUTE PROCEDURE function' do
    expect(subject.references).to contain_exactly(
      build_reference(:relation, 'some_table'), build_reference(:function, 'nonexistent_function')
    )
  end
end
