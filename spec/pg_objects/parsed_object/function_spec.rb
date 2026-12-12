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
          RETURNS SETOF app.orders AS 'SELECT 1' LANGUAGE sql
      SQL
    end

    it 'references argument types, functions of defaults, %TYPE relations and the return type, in that order' do
      expect(subject.references).to eq(
        [
          build_reference(:type, 'app.my_t'), build_reference(:type, 'text'), build_reference(:function, 'dflt'),
          build_reference(:relation, 'users'), build_reference(:type, 'app.orders')
        ]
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

  context 'with an SQL-standard RETURN body' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(a app.my_t) RETURNS app.res_t LANGUAGE sql RETURN g(a)::other_t') }

    it 'references the argument and return types and the objects of the body' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'app.my_t'), build_reference(:type, 'app.res_t'),
        build_reference(:function, 'g'), build_reference(:type, 'other_t')
      )
    end
  end

  context 'with a BEGIN ATOMIC body' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE FUNCTION f() RETURNS int LANGUAGE sql
        BEGIN ATOMIC
          INSERT INTO app.log VALUES (1);
          SELECT g();
        END
      SQL
    end

    it 'references the objects of every body statement' do
      expect(subject.references).to contain_exactly(build_reference(:relation, 'app.log'), build_reference(:function, 'g'))
    end
  end

  context 'with a LANGUAGE sql string body' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE FUNCTION f(a int, b int) RETURNS int AS $$
          WITH recent AS (SELECT * FROM app.orders)
          SELECT count(*)::app.cnt FROM recent JOIN users u ON u.id = a WHERE g($1, b);
          DELETE FROM app.log
        $$ LANGUAGE sql
      SQL
    end

    it 'references the relations, functions and types of the body, not its parameters or CTEs' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.orders'), build_reference(:function, 'count'),
        build_reference(:type, 'app.cnt'), build_reference(:relation, 'users'),
        build_reference(:function, 'g'), build_reference(:relation, 'app.log')
      )
    end
  end

  context 'with the language name in another case' do
    let(:stmt) { parse_statement("CREATE FUNCTION f() RETURNS int LANGUAGE 'SQL' AS 'SELECT g()'") }

    it 'still inspects the SQL body' do
      expect(subject.references).to eq([build_reference(:function, 'g')])
    end
  end

  context 'with an unparseable SQL body' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(a app.my_t) RETURNS int AS $$ SELEC g() FROM t $$ LANGUAGE sql') }

    it 'references only the signature types' do
      expect(subject.references).to eq([build_reference(:type, 'app.my_t')])
    end
  end

  context 'with a body CTE named like the table of a %TYPE argument' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE FUNCTION f(a recent.id%TYPE) RETURNS int LANGUAGE sql
        BEGIN ATOMIC
          WITH recent AS (SELECT 1 AS id) SELECT id FROM recent;
        END
      SQL
    end

    it 'keeps the argument table reference' do
      expect(subject.references).to eq([build_reference(:relation, 'recent')])
    end
  end

  context 'with a string body and no LANGUAGE clause' do
    let(:stmt) { parse_statement("CREATE FUNCTION f() RETURNS int AS 'SELECT g()'") }

    it 'ignores the body' do
      expect(subject.references).to eq([])
    end
  end

  context 'with LANGUAGE sql and no body' do
    let(:stmt) { parse_statement('CREATE FUNCTION f() RETURNS int LANGUAGE sql') }

    it 'references nothing' do
      expect(subject.references).to eq([])
    end
  end

  context 'with a recursive SQL function' do
    let(:stmt) { parse_statement('CREATE FUNCTION app.f(n int) RETURNS int AS $$ SELECT app.f(n - 1) $$ LANGUAGE sql') }

    it 'references itself, leaving the self-edge to the manager to drop' do
      expect(subject.references).to eq([build_reference(:function, 'app.f')])
    end
  end

  context 'with a LANGUAGE sql string body and a polymorphic argument' do
    let(:stmt) do
      parse_statement('CREATE FUNCTION f(a app.my_t, b anyelement) RETURNS app.res_t AS $$ SELECT g(b) FROM users $$ LANGUAGE sql')
    end

    it 'ignores the body' do
      expect(subject.references).to eq(
        [build_reference(:type, 'app.my_t'), build_reference(:type, 'anyelement'), build_reference(:type, 'app.res_t')]
      )
    end
  end

  %w[
    anyelement anyarray anynonarray anyenum anyrange anymultirange
    anycompatible anycompatiblearray anycompatiblenonarray anycompatiblerange anycompatiblemultirange
  ].each do |type|
    context "with a LANGUAGE sql string body and a schema-qualified #{type} argument" do
      let(:stmt) { parse_statement("CREATE FUNCTION f(b pg_catalog.#{type}) RETURNS int AS $$ SELECT g(b) $$ LANGUAGE sql") }

      it 'ignores the body' do
        expect(subject.references).to eq([])
      end
    end
  end

  %w[IN INOUT VARIADIC].each do |mode|
    context "with a LANGUAGE sql string body and a polymorphic #{mode} argument" do
      let(:stmt) { parse_statement("CREATE FUNCTION f(#{mode} b pg_catalog.anyarray) RETURNS int AS $$ SELECT g(b) $$ LANGUAGE sql") }

      it 'ignores the body' do
        expect(subject.references).to eq([])
      end
    end
  end

  context 'with a LANGUAGE sql string body and only a polymorphic OUT argument' do
    let(:stmt) do
      parse_statement('CREATE FUNCTION f(a int, OUT b anyelement) AS $$ SELECT g(a) $$ LANGUAGE sql')
    end

    it 'references the body' do
      expect(subject.references).to eq([build_reference(:type, 'anyelement'), build_reference(:function, 'g')])
    end
  end

  context 'with a LANGUAGE sql string body and only a polymorphic RETURNS TABLE column' do
    let(:stmt) do
      parse_statement('CREATE FUNCTION f(a int) RETURNS TABLE (b anyelement) AS $$ SELECT g(a) $$ LANGUAGE sql')
    end

    it 'references the body' do
      expect(subject.references).to eq([build_reference(:type, 'anyelement'), build_reference(:function, 'g')])
    end
  end

  context 'with a %TYPE argument whose column is named like a polymorphic type' do
    let(:stmt) do
      parse_statement('CREATE FUNCTION f(a t.anyelement%TYPE) RETURNS int AS $$ SELECT g(a) $$ LANGUAGE sql')
    end

    it 'references the body' do
      expect(subject.references).to eq([build_reference(:relation, 't'), build_reference(:function, 'g')])
    end
  end

  context 'with an SQL-standard body and a polymorphic argument' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(b anyelement) RETURNS anyelement RETURN g(b)') }

    it 'references the body' do
      expect(subject.references).to eq([build_reference(:type, 'anyelement'), build_reference(:function, 'g')])
    end
  end

  context 'with a PL/pgSQL body' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE FUNCTION f(a app.my_t) RETURNS int AS $$
        BEGIN
          PERFORM g();
          INSERT INTO app.log SELECT * FROM app.balances;
          RETURN 1;
        END
        $$ LANGUAGE plpgsql
      SQL
    end

    it 'ignores the body' do
      expect(subject.references).to eq([build_reference(:type, 'app.my_t')])
    end
  end

  context 'with a C function' do
    let(:stmt) { parse_statement("CREATE FUNCTION f() RETURNS int AS 'SELECT g()', 'symbol' LANGUAGE c") }

    it 'ignores the object file and link symbol' do
      expect(subject.references).to eq([])
    end
  end

  context 'with a C-language function' do
    let(:stmt) do
      parse_statement("CREATE FUNCTION b_in(cstring, d users.id%TYPE DEFAULT dflt()) RETURNS app.b AS 'mod', 'b_in' LANGUAGE C STRICT")
    end

    it 'lets its argument and return types be satisfied by a shell type' do
      expect(subject.references).to contain_exactly(
        build_reference(:type, 'cstring', accepts_shell: true), build_reference(:relation, 'users'),
        build_reference(:function, 'dflt'), build_reference(:type, 'app.b', accepts_shell: true)
      )
    end
  end

  context 'with an internal-language function given as a quoted, upper-case name' do
    let(:stmt) { parse_statement("CREATE FUNCTION r_canon(r) RETURNS r AS 'r_canon' LANGUAGE 'INTERNAL'") }

    it 'lets its argument and return types be satisfied by a shell type' do
      expect(subject.references).to eq([build_reference(:type, 'r', accepts_shell: true)])
    end
  end

  context 'with an SQL-standard body and no LANGUAGE clause' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(v b) RETURNS b RETURN v') }

    it 'needs the full definition of its argument and return types' do
      expect(subject.references).to eq([build_reference(:type, 'b')])
    end
  end

  context 'with a function in another language' do
    let(:stmt) { parse_statement('CREATE FUNCTION f(v b) RETURNS b AS $$ BEGIN RETURN v; END $$ LANGUAGE plpgsql') }

    it 'needs the full definition of its argument and return types' do
      expect(subject.references).to eq([build_reference(:type, 'b')])
    end
  end

  it 'references nothing with built-in argument and return types' do
    expect(subject.references).to eq([])
  end
end
