# frozen_string_literal: true

#
# Returns an object of the respective class based on the provided parsed query
# (its first statement), or on a single statement node
#
class PgObjects::ParsedObjectFactory
  DISPATCH = {
    composite_type_stmt: PgObjects::ParsedObject::Type,
    create_conversion_stmt: PgObjects::ParsedObject::Conversion,
    create_domain_stmt: PgObjects::ParsedObject::Domain,
    create_enum_stmt: PgObjects::ParsedObject::EnumType,
    create_event_trig_stmt: PgObjects::ParsedObject::EventTrigger,
    create_extension_stmt: PgObjects::ParsedObject::Extension,
    create_function_stmt: PgObjects::ParsedObject::Function,
    create_op_class_stmt: PgObjects::ParsedObject::OperatorClass,
    create_policy_stmt: PgObjects::ParsedObject::Policy,
    create_range_stmt: PgObjects::ParsedObject::RangeType,
    create_seq_stmt: PgObjects::ParsedObject::Sequence,
    create_stmt: PgObjects::ParsedObject::Table,
    create_trig_stmt: PgObjects::ParsedObject::Trigger,
    index_stmt: PgObjects::ParsedObject::Index,
    rule_stmt: PgObjects::ParsedObject::Rule,
    view_stmt: PgObjects::ParsedObject::View
  }.freeze

  DEFINE_STMT_DISPATCH = {
    OBJECT_AGGREGATE: PgObjects::ParsedObject::Aggregate,
    OBJECT_OPERATOR: PgObjects::ParsedObject::Operator,
    OBJECT_TSPARSER: PgObjects::ParsedObject::TextSearchParser,
    OBJECT_TSTEMPLATE: PgObjects::ParsedObject::TextSearchTemplate,
    OBJECT_TYPE: PgObjects::ParsedObject::BaseType
  }.freeze

  CREATE_TABLE_AS_DISPATCH = {
    OBJECT_MATVIEW: PgObjects::ParsedObject::MaterializedView,
    OBJECT_TABLE: PgObjects::ParsedObject::TableAs
  }.freeze

  # Parsed object of the first statement of a parsed query; raises
  # PgObjects::UnknownObjectTypeError when it defines no known object or has
  # no statement at all (an empty or comment-only source).
  def self.create_object(input_data)
    first = input_data.tree.stmts.first
    raise PgObjects::UnknownObjectTypeError, 'no statement defines an object' unless first

    new(first.stmt).create_object
  end

  # Parsed object of a single statement node, or nil when the statement
  # defines no known object.
  def self.recognize(stmt)
    new(stmt).recognize
  end

  def initialize(stmt)
    @stmt = stmt
  end

  def create_object
    determine_class.new(stmt)
  end

  def recognize
    dispatch_class&.new(stmt)
  end

  private

  attr_reader :stmt

  def determine_class
    dispatch_class || raise(PgObjects::UnknownObjectTypeError, "unknown object type: #{stmt.node}")
  end

  def dispatch_class
    case stmt.node
    when :define_stmt
      DEFINE_STMT_DISPATCH[stmt.define_stmt.kind]
    when :create_table_as_stmt
      CREATE_TABLE_AS_DISPATCH[stmt.create_table_as_stmt.objtype]
    else
      DISPATCH[stmt.node]
    end
  end
end
