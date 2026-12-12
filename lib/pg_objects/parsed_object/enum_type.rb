# frozen_string_literal: true

#
# ENUM TYPE object representation (CREATE TYPE ... AS ENUM)
#
class PgObjects::ParsedObject::EnumType < PgObjects::ParsedObject::Base
  object_kind :type

  def name
    extract_name { stmt.create_enum_stmt.type_name.last.string.sval }
  end

  private

  def schema
    extract_name { qualifier(stmt.create_enum_stmt.type_name) }
  end
end
