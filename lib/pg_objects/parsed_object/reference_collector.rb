# frozen_string_literal: true

##
# Collects the objects a pg_query parse subtree refers to, as
# PgObjects::ParsedObject::Reference values:
#
# - every RangeVar is a +:relation+ reference
# - every FuncCall is a +:function+ reference
# - every TypeName (column, cast, argument type, ...) is a +:type+ reference
#   to its element type, so +my_type[]+ refers to +my_type+; a +%TYPE+ type
#   (+tbl.col%TYPE+) is a +:relation+ reference to its table instead
# - the object targeted by +GRANT+/+REVOKE+, +ALTER FUNCTION+ (+PROCEDURE+,
#   +ROUTINE+, +AGGREGATE+, +OPERATOR+: +OWNER TO+, +SET SCHEMA+, attribute
#   changes) and +COMMENT ON+, which name it as a bare name list or as a name
#   with argument types rather than as a RangeVar: functions, procedures,
#   routines and aggregates are +:function+ references, operators
#   +:operator+, types and domains +:type+, and tables, views, materialized
#   views, sequences and foreign tables +:relation+; a column, constraint,
#   trigger, policy or rule refers to the +:relation+ it belongs to
#
# Types qualified with +pg_catalog+ are skipped: pg_query qualifies the
# SQL-standard spellings of built-in types (+int+, +varchar+, ...) that way, and
# no managed object lives in +pg_catalog+.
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
  # Kind of reference for the object type a statement targets.
  TARGET_KINDS = {
    OBJECT_FUNCTION: :function, OBJECT_PROCEDURE: :function, OBJECT_ROUTINE: :function, OBJECT_AGGREGATE: :function,
    OBJECT_OPERATOR: :operator,
    OBJECT_TYPE: :type, OBJECT_DOMAIN: :type,
    OBJECT_TABLE: :relation, OBJECT_VIEW: :relation, OBJECT_MATVIEW: :relation, OBJECT_SEQUENCE: :relation,
    OBJECT_FOREIGN_TABLE: :relation
  }.freeze

  # Object types named by their relation's name followed by their own name;
  # they refer to the relation.
  RELATION_MEMBER_TYPES = %i[OBJECT_COLUMN OBJECT_TABCONSTRAINT OBJECT_TRIGGER OBJECT_POLICY OBJECT_RULE].freeze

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

  # References named by the options of a definition list (+CREATE TYPE b
  # (INPUT = ...)+, +CREATE AGGREGATE a (...) (SFUNC = ...)+), given as pg_query
  # DefElem nodes. +kinds+ maps an option name to the kind of object it names;
  # other options, and options whose value is missing or not a name (a string,
  # a number), are skipped. Type options follow the TypeName rules above. An
  # operator name (+SORTOP = <+) comes as a plain name list instead.
  def self.definition_references(definition, kinds)
    definition.flat_map do |item|
      option = item.def_elem
      kind = kinds[option.defname]
      kind ? option_references(kind, option.arg) : []
    end.uniq
  end

  def self.option_references(kind, arg)
    if arg&.type_name
      kind == :type ? collect(arg.type_name) : [name_list_reference(kind, arg.type_name.names)]
    elsif arg&.list
      [name_list_reference(kind, arg.list.items)]
    else
      []
    end
  end
  private_class_method :option_references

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
    when PgQuery::TypeName
      visit_type_name(node)
    else
      visit_targets(node)
    end
  end

  # The object a +GRANT+, +ALTER+ or +COMMENT+ statement targets; other nodes
  # target nothing. A +GRANT ... ON ALL FUNCTIONS IN SCHEMA+ lists schema
  # names, which are no targets.
  def visit_targets(node)
    case node
    when PgQuery::GrantStmt
      node.objects.each { |object| add_target(node.objtype, object) }
    when PgQuery::AlterOwnerStmt, PgQuery::AlterObjectSchemaStmt
      add_target(node.object_type, node.object)
    when PgQuery::AlterFunctionStmt
      add_target(node.objtype, node.func)
    when PgQuery::CommentStmt
      add_target(node.objtype, node.object)
    end
  end

  # A TypeName target is collected as any other TypeName, and a RangeVar
  # target as any other RangeVar.
  def add_target(objtype, object)
    object = object[object.node.to_s] if object.is_a?(PgQuery::Node)
    names = target_names(object)
    return unless names

    if RELATION_MEMBER_TYPES.include?(objtype)
      @references << self.class.name_list_reference(:relation, names[0...-1])
    elsif TARGET_KINDS.key?(objtype)
      @references << self.class.name_list_reference(TARGET_KINDS[objtype], names)
    end
  end

  def target_names(object)
    case object
    when PgQuery::ObjectWithArgs then object.objname
    when PgQuery::List then object.items
    end
  end

  def visit_type_name(type_name)
    names = type_name.names.map { |item| item.string.sval }
    if type_name.pct_type
      @references << PgObjects::ParsedObject::Reference.build(:relation, names[-2], schema: names[-3])
    elsif names[-2] != 'pg_catalog'
      @references << PgObjects::ParsedObject::Reference.build(:type, names[-1], schema: names[-2])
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
