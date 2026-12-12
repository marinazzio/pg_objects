# frozen_string_literal: true

RSpec.describe PgObjects::ParsedObject::ReferenceCollector do
  include DbObjectHelpers

  let(:select_stmt) { parse_statement(sql).select_stmt }

  context 'with relations and functions' do
    let(:sql) { 'SELECT f(a), app.g(b) FROM t1 JOIN app.t2 ON true WHERE EXISTS (SELECT 1 FROM t3)' }

    it 'collects them in order of appearance, schema-qualified where the SQL qualifies them' do
      expect(described_class.collect(select_stmt)).to eq(
        [
          build_reference(:function, 'f'), build_reference(:function, 'app.g'),
          build_reference(:relation, 't1'), build_reference(:relation, 'app.t2'),
          build_reference(:relation, 't3')
        ]
      )
    end
  end

  context 'with a CTE' do
    let(:sql) { 'WITH x AS (SELECT * FROM t1) SELECT * FROM x JOIN app.x ON true' }

    it 'collects relations inside the CTE but not the CTE name, keeping a qualified relation of the same name' do
      expect(described_class.collect(select_stmt)).to eq(
        [build_reference(:relation, 'app.x'), build_reference(:relation, 't1')]
      )
    end
  end

  context 'with a CTE reading the table it is named after' do
    let(:sql) { 'WITH users AS (SELECT * FROM users WHERE active) SELECT * FROM users' }

    it 'collects the table read inside the CTE' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:relation, 'users')])
    end
  end

  context 'with a CTE inside a subquery named like a table of the outer query' do
    let(:sql) { 'SELECT * FROM users WHERE id IN (WITH users AS (SELECT 1 AS id) SELECT id FROM users)' }

    it 'collects the outer table' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:relation, 'users')])
    end
  end

  context 'with sibling CTEs' do
    let(:sql) { 'WITH a AS (SELECT * FROM b), b AS (SELECT * FROM a) SELECT * FROM a, b' }

    it 'lets a CTE see only the CTEs before it' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:relation, 'b')])
    end
  end

  context 'with recursive CTEs' do
    let(:sql) do
      'WITH RECURSIVE a AS (SELECT * FROM b UNION ALL SELECT * FROM a), b AS (SELECT * FROM t1) SELECT * FROM a'
    end

    it 'lets every CTE see all CTEs of its clause, itself included' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:relation, 't1')])
    end
  end

  context 'with a nested WITH inside a CTE' do
    let(:sql) { 'WITH a AS (WITH b AS (SELECT * FROM t1) SELECT * FROM b, a) SELECT * FROM a, b' }

    it 'scopes the inner CTE to its own query and leaves the outer CTE unseen in its own body' do
      expect(described_class.collect(select_stmt)).to eq(
        [build_reference(:relation, 'b'), build_reference(:relation, 'a'), build_reference(:relation, 't1')]
      )
    end
  end

  context 'with an outer CTE read inside a subquery that has its own WITH' do
    let(:sql) { 'WITH a AS (SELECT 1) SELECT * FROM (WITH b AS (SELECT * FROM a) SELECT * FROM a, b) AS s' }

    it 'keeps the outer CTE visible in the subquery and in its CTEs' do
      expect(described_class.collect(select_stmt)).to eq([])
    end
  end

  context 'with a data-modifying CTE' do
    let(:sql) { 'WITH moved AS (DELETE FROM moved RETURNING *) INSERT INTO archive SELECT * FROM moved' }
    let(:insert_stmt) { parse_statement(sql).insert_stmt }

    it 'collects the modified table and the target, not the CTE read by the main query' do
      expect(described_class.collect(insert_stmt)).to eq(
        [build_reference(:relation, 'archive'), build_reference(:relation, 'moved')]
      )
    end
  end

  context 'with a function named like a CTE' do
    let(:sql) { 'WITH x AS (SELECT 1) SELECT x() FROM x' }

    it 'keeps the function' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:function, 'x')])
    end
  end

  context 'with repeated references' do
    let(:sql) { 'SELECT f(a), f(b) FROM t1, t1 AS t1_again' }

    it 'collects each reference once' do
      expect(described_class.collect(select_stmt)).to eq(
        [build_reference(:function, 'f'), build_reference(:relation, 't1')]
      )
    end
  end

  context 'with a set-returning function in FROM' do
    let(:sql) { 'SELECT * FROM app.srf(1)' }

    it 'collects the function' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:function, 'app.srf')])
    end
  end

  context 'with no references' do
    let(:sql) { 'SELECT 1, 2' }

    it 'collects nothing' do
      expect(described_class.collect(select_stmt)).to eq([])
    end
  end

  context 'with type casts' do
    let(:sql) { 'SELECT x::my_t, y::app.money_t, z::my_t' }

    it 'collects the cast types as type references, schema-qualified where the SQL qualifies them' do
      expect(described_class.collect(select_stmt)).to eq(
        [build_reference(:type, 'my_t'), build_reference(:type, 'app.money_t')]
      )
    end
  end

  context 'with an array type' do
    let(:sql) { 'SELECT x::app.my_t[], y::my_t[][]' }

    it 'collects the element type' do
      expect(described_class.collect(select_stmt)).to eq(
        [build_reference(:type, 'app.my_t'), build_reference(:type, 'my_t')]
      )
    end
  end

  context 'with a database-qualified type' do
    let(:sql) { 'SELECT x::mydb.app.my_t' }

    it 'collects the type with its schema' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:type, 'app.my_t')])
    end
  end

  context 'with types pg_query qualifies with pg_catalog' do
    let(:sql) { 'SELECT CAST(x AS int), y::varchar(3)[], z::pg_catalog.text, v::mydb.pg_catalog.int4, w::text' }

    it 'collects only the unqualified built-in name, which no managed object can match' do
      expect(described_class.collect(select_stmt)).to eq([build_reference(:type, 'text')])
    end
  end

  it 'collects a %TYPE type as a reference to its relation' do
    parameters = parse_statement(<<~SQL).create_function_stmt.parameters
      CREATE FUNCTION f(a users.id%TYPE, b app.accounts.balance%TYPE) RETURNS int AS 'SELECT 1' LANGUAGE sql
    SQL

    expect(described_class.collect(parameters)).to eq(
      [build_reference(:relation, 'users'), build_reference(:relation, 'app.accounts')]
    )
  end

  it 'collects the options of a definition list named in the kinds map' do
    definition = parse_statement(<<~SQL).define_stmt.definition
      CREATE TYPE b (INPUT = app.b_in, OUTPUT = b_out, ELEMENT = my_t[], LIKE = pg_catalog.int4, ALIGNMENT = int4)
    SQL
    kinds = { 'input' => :function, 'output' => :function, 'element' => :type, 'like' => :type }

    expect(described_class.definition_references(definition, kinds)).to eq(
      [build_reference(:function, 'app.b_in'), build_reference(:function, 'b_out'), build_reference(:type, 'my_t')]
    )
  end

  it 'collects definition options whose value is an operator name list' do
    definition = parse_statement(<<~SQL).define_stmt.definition
      CREATE AGGREGATE a (int) (SFUNC = f, STYPE = int, SORTOP = OPERATOR(app.<))
    SQL

    expect(described_class.definition_references(definition, { 'sortop' => :operator })).to eq(
      [build_reference(:operator, 'app.<')]
    )
  end

  it 'skips definition options whose value is missing or not a name' do
    definition = parse_statement("CREATE TYPE b (INPUT = 'b_in', INTERNALLENGTH = 16, PASSEDBYVALUE)").define_stmt.definition
    kinds = { 'input' => :function, 'internallength' => :type, 'passedbyvalue' => :type }

    expect(described_class.definition_references(definition, kinds)).to eq([])
  end

  statement_targets = {
    'GRANT EXECUTE ON FUNCTION app.f(int) TO r' => [%i[function app.f]],
    'GRANT EXECUTE ON FUNCTION f(money) TO r' => [%i[function f], %i[type money]],
    'REVOKE EXECUTE ON PROCEDURE p(int) FROM r' => [%i[function p]],
    'GRANT EXECUTE ON ROUTINE f TO r' => [%i[function f]],
    'GRANT USAGE ON TYPE app.t TO r' => [%i[type app.t]],
    'GRANT USAGE ON DOMAIN d TO r' => [%i[type d]],
    'GRANT SELECT ON app.x TO r' => [%i[relation app.x]],
    'GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA app TO r' => [],
    'ALTER FUNCTION f(int) OWNER TO r' => [%i[function f]],
    'ALTER PROCEDURE app.p() SET SCHEMA other' => [%i[function app.p]],
    'ALTER ROUTINE f() STABLE' => [%i[function f]],
    'ALTER OPERATOR app.+ (int, int) OWNER TO r' => [%i[operator app.+]],
    'ALTER TABLE t OWNER TO r' => [%i[relation t]],
    "COMMENT ON TABLE app.x IS 'c'" => [%i[relation app.x]],
    "COMMENT ON VIEW v IS 'c'" => [%i[relation v]],
    "COMMENT ON MATERIALIZED VIEW mv IS 'c'" => [%i[relation mv]],
    "COMMENT ON SEQUENCE s IS 'c'" => [%i[relation s]],
    "COMMENT ON COLUMN app.x.c IS 'c'" => [%i[relation app.x]],
    "COMMENT ON COLUMN x.c IS 'c'" => [%i[relation x]],
    "COMMENT ON TRIGGER trg ON app.x IS 'c'" => [%i[relation app.x]],
    "COMMENT ON FUNCTION f(int) IS 'c'" => [%i[function f]],
    "COMMENT ON AGGREGATE app.a(int) IS 'c'" => [%i[function app.a]],
    "COMMENT ON PROCEDURE p() IS 'c'" => [%i[function p]],
    "COMMENT ON TYPE app.t IS 'c'" => [%i[type app.t]],
    "COMMENT ON DOMAIN d IS 'c'" => [%i[type d]],
    "COMMENT ON OPERATOR app.+ (int, int) IS 'c'" => [%i[operator app.+]],
    "COMMENT ON SCHEMA app IS 'c'" => [],
    "COMMENT ON COLLATION app.c IS 'c'" => []
  }.freeze

  where(:sql, :targets) { statement_targets.to_a }

  with_them do
    it 'collects the object a statement targets' do
      expected = targets.map { |kind, name| build_reference(kind, name.to_s) }

      expect(described_class.collect(parse_statement(sql))).to eq(expected)
    end
  end

  it 'collects across several nodes and skips nil ones' do
    first = parse_statement('SELECT * FROM t1').select_stmt
    second = parse_statement('SELECT f()').select_stmt

    expect(described_class.collect(first, nil, second)).to eq(
      [build_reference(:relation, 't1'), build_reference(:function, 'f')]
    )
  end

  it 'collects nothing without nodes' do
    expect(described_class.collect).to eq([])
  end

  it 'builds a reference from a schema-qualified name list' do
    funcname = parse_statement('SELECT app.f()').select_stmt.target_list[0].res_target.val.func_call.funcname

    expect(described_class.name_list_reference(:function, funcname)).to eq(build_reference(:function, 'app.f'))
  end

  it 'builds a reference from an unqualified name list' do
    funcname = parse_statement('SELECT f()').select_stmt.target_list[0].res_target.val.func_call.funcname

    expect(described_class.name_list_reference(:function, funcname)).to eq(build_reference(:function, 'f'))
  end
end
