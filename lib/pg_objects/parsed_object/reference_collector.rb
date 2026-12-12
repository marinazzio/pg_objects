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
#
# Types qualified with +pg_catalog+ are skipped: pg_query qualifies the
# SQL-standard spellings of built-in types (+int+, +varchar+, ...) that way, and
# no managed object lives in +pg_catalog+.
#
# Names keep the schema the SQL gives them. Unqualified relations named like
# a CTE of the walked subtree are dropped: they read the CTE, not a relation.
# CTE scoping is not tracked, so a real relation sharing a CTE name anywhere in
# the subtree is dropped too, unless it is schema-qualified.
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
    end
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
    @cte_names = []
  end

  def collect(nodes)
    nodes.each { |node| walk(node) }
    @references.uniq.reject { |reference| cte_reference?(reference) }
  end

  private

  def walk(node)
    visit(node)
    children(node).each { |child| walk(child) }
  end

  def visit(node)
    case node
    when PgQuery::RangeVar
      @references << PgObjects::ParsedObject::Reference.build(:relation, node.relname, schema: node.schemaname)
    when PgQuery::FuncCall
      @references << self.class.name_list_reference(:function, node.funcname)
    when PgQuery::TypeName
      visit_type_name(node)
    when PgQuery::CommonTableExpr
      @cte_names << node.ctename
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

  # A PgQuery::Node wraps one node in a oneof of every node type, so only the
  # field that is set is followed instead of scanning all of them.
  def children(node)
    case node
    when PgQuery::Node
      [node[node.node.to_s]]
    when Google::Protobuf::RepeatedField
      node
    when Google::Protobuf::MessageExts
      node.class.descriptor.map { |field| field.get(node) }
    else
      []
    end
  end

  def cte_reference?(reference)
    reference.kind == :relation && @cte_names.include?(reference.name)
  end
end
