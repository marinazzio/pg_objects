# frozen_string_literal: true

#
# OPERATOR CLASS object representation
#
class PgObjects::ParsedObject::OperatorClass < PgObjects::ParsedObject::Base
  ITEM_KINDS = { 1 => :operator, 2 => :function }.freeze

  def name
    extract_name { stmt.create_op_class_stmt.opclassname.last.string.sval }
  end

  # The indexed type, the operators, the support functions, the types they are
  # declared for and the storage type. The operator family is left out: no
  # managed object defines one.
  def references
    extract_name do
      op_class = stmt.create_op_class_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(op_class) |
        op_class.items.filter_map { |item| item_reference(item.create_op_class_item) }
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_op_class_stmt.opclassname) }
  end

  # An OPERATOR or FUNCTION item names its operator or function; a STORAGE
  # item has only a type, collected with the others.
  def item_reference(item)
    kind = ITEM_KINDS[item.itemtype]
    PgObjects::ParsedObject::ReferenceCollector.name_list_reference(kind, item.name.objname) if kind
  end
end
