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
