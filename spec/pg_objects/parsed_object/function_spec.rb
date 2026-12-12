# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Function do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with argument and return types' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE FUNCTION app.f(a app.my_t[], b integer, c text DEFAULT dflt(), d users.id%TYPE)
          RETURNS SETOF app.orders AS 'SELECT * FROM hidden' LANGUAGE sql
      SQL
    end

    it 'references argument types, functions of defaults, %TYPE relations and the return type, not the body' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.my_t'), build_reference(:type, 'text'), build_reference(:function, 'dflt'),
        build_reference(:relation, 'users'), build_reference(:type, 'app.orders')
      )
    end
  end

  context 'with RETURNS TABLE' do
    let(:stmt) do
      parse_statement('CREATE FUNCTION f(x int) RETURNS TABLE (s app.status, n bigint) AS $$ SELECT 1 $$ LANGUAGE sql')
    end

    it 'references the column types' do
      expect(subject.references).to eq([build_reference(:type, 'app.status')])
    end
  end

  context 'with an SQL-standard body' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(a app.my_t) RETURNS app.res_t LANGUAGE sql RETURN g(a)::other_t') }

    it 'references the argument and return types, not the body' do
      expect(subject.references).to contain_exactly(build_reference(:type, 'app.my_t'), build_reference(:type, 'app.res_t'))
    end
  end

  it 'references nothing with built-in argument and return types' do
    expect(subject.references).to eq([])
  end
end
