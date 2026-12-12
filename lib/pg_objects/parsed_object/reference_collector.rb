# frozen_string_literal: true

##
# Collects the objects a pg_query parse subtree refers to, as
# PgObjects::ParsedObject::Reference values:
#
# - every RangeVar is a +:relation+ reference
# - every FuncCall is a +:function+ reference
#
# Names keep the schema the SQL gives them. An unqualified relation that names
# a CTE visible where it appears reads the CTE, not a relation, and is dropped.
# CTE visibility follows PostgreSQL: a CTE is visible in the main query of its
# WITH clause and in the CTEs after it in that clause, not in its own body;
# under WITH RECURSIVE every CTE of the clause is visible in every CTE body.
# A CTE of a subquery is not visible outside that subquery.
#
# References come in walk order, each once.
#
#   ReferenceCollector.collect(stmt.view_stmt.query)
class PgObjects::ParsedObject::ReferenceCollector
  # Collects references from the given nodes; nil nodes are skipped.
  def self.collect(*nodes)
    new.collect(nodes)
  end

  # Builds a reference from a pg_query name list (a FuncCall funcname, a
  # trigger funcname, ...): the last element is the name, the one before it,
  # if any, the schema.
  def self.name_list_reference(kind, list)
    names = list.map { |item| item.string.sval }
    PgObjects::ParsedObject::Reference.build(kind, names[-1], schema: names[-2])
  end

  def initialize
    @references = []
  end

  def collect(nodes)
    nodes.each { |node| walk(node, []) }
    @references.uniq
  end

  private

  # +ctes+ holds the names of the CTEs visible at +node+. A PgQuery::Node
  # wraps one node in a oneof of every node type, so only the field that is set
  # is followed instead of scanning all of them.
  def walk(node, ctes)
    case node
    when PgQuery::Node
      walk(node[node.node.to_s], ctes)
    when Google::Protobuf::RepeatedField
      node.each { |child| walk(child, ctes) }
    when PgQuery::WithClause
      walk_with_clause(node, ctes)
    when Google::Protobuf::MessageExts
      walk_message(node, ctes)
    end
  end

  def visit(node, ctes)
    case node
    when PgQuery::RangeVar
      add_relation(node, ctes)
    when PgQuery::FuncCall
      @references << self.class.name_list_reference(:function, node.funcname)
    end
  end

  def add_relation(node, ctes)
    return if node.schemaname.empty? && ctes.include?(node.relname)

    @references << PgObjects::ParsedObject::Reference.build(:relation, node.relname, schema: node.schemaname)
  end

  # The CTEs of a statement's WITH clause are visible in the rest of the
  # statement; the clause itself is walked with the outer CTEs only.
  def walk_message(node, ctes)
    visit(node, ctes)
    with_clause = with_clause_of(node)
    inner_ctes = with_clause ? ctes + cte_names(with_clause) : ctes

    node.class.descriptor.each do |field|
      value = field.get(node)
      walk(value, value.equal?(with_clause) ? ctes : inner_ctes)
    end
  end

  def walk_with_clause(with_clause, ctes)
    names = cte_names(with_clause)

    with_clause.ctes.each_with_index do |cte, index|
      visible = with_clause.recursive ? names : names.first(index)
      walk(cte.common_table_expr.ctequery, ctes + visible)
    end
  end

  def with_clause_of(node)
    node.class.descriptor.lookup('with_clause')&.get(node)
  end

  def cte_names(with_clause)
    with_clause.ctes.map { |cte| cte.common_table_expr.ctename }
  end
end
