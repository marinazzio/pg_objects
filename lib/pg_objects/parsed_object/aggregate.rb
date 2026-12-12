# frozen_string_literal: true

#
# AGGREGATE object representation
#
class PgObjects::ParsedObject::Aggregate < PgObjects::ParsedObject::Base
  object_kind :function

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  private

  def schema
    extract_name { qualifier(stmt.define_stmt.defnames) }
  end
end
