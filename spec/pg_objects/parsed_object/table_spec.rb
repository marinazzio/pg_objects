# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::Table do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with column types, defaults, checks and foreign keys' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE TABLE app.orders (
          id integer DEFAULT app.next_id(),
          status app.status NOT NULL CHECK (valid_status(status)),
          tags tag[],
          customer_id integer REFERENCES app.customers (id),
          parent_id integer REFERENCES app.orders (id),
          total numeric GENERATED ALWAYS AS (calc_total(id)) STORED,
          CONSTRAINT owner_fk FOREIGN KEY (customer_id) REFERENCES owners (id)
        )
      SQL
    end

    it 'references column types, functions of defaults and checks, and referenced tables' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'app.next_id'), build_reference(:type, 'app.status'),
        build_reference(:function, 'valid_status'), build_reference(:type, 'tag'),
        build_reference(:relation, 'app.customers'), build_reference(:relation, 'app.orders'),
        build_reference(:function, 'calc_total'), build_reference(:relation, 'owners')
      )
    end
  end

  context 'with INHERITS and LIKE' do
    let(:stmt) { parse_statement('CREATE TABLE t (LIKE app.template, extra int) INHERITS (parent)') }

    it 'references the LIKE source and the parent' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.template'), build_reference(:relation, 'parent')
      )
    end
  end

  context 'with a partition' do
    let(:stmt) { parse_statement('CREATE TABLE t_2024 PARTITION OF app.t FOR VALUES FROM (to_day(1)) TO (MAXVALUE)') }

    it 'references the partitioned table and the functions of the bounds' do
      expect(subject.references).to contain_exactly(
        build_reference(:relation, 'app.t'), build_reference(:function, 'to_day')
      )
    end
  end

  context 'with a partition key expression' do
    let(:stmt) { parse_statement('CREATE TABLE t (at integer) PARTITION BY RANGE (day_of(at))') }

    it 'references the functions of the key' do
      expect(subject.references).to eq([build_reference(:function, 'day_of')])
    end
  end

  context 'with a typed table' do
    let(:stmt) { parse_statement('CREATE TABLE t OF app.row_t') }

    it 'references the type' do
      expect(subject.references).to eq([build_reference(:type, 'app.row_t')])
    end
  end

  it 'references nothing with built-in column types only' do
    expect(subject.references).to eq([])
  end
end
