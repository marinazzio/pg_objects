# frozen_string_literal: true

#
# RANGE TYPE object representation (CREATE TYPE ... AS RANGE)
#
class PgObjects::ParsedObject::RangeType < PgObjects::ParsedObject::Base
  object_kind :type

  OPTION_KINDS = { 'subtype' => :type, 'subtype_diff' => :function, 'canonical' => :function }.freeze

  def name
    extract_name { stmt.create_range_stmt.type_name.last.string.sval }
  end

  # The subtype and the subtype_diff and canonical functions.
  def references
    extract_name do
      PgObjects::ParsedObject::ReferenceCollector.definition_references(stmt.create_range_stmt.params, OPTION_KINDS)
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_range_stmt.type_name) }
  end
end
