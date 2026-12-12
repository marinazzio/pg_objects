# frozen_string_literal: true

#
# TABLE object representation
#
class PgObjects::ParsedObject::Table < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.create_stmt.relation.relname }
  end

  private

  def schema
    extract_name { stmt.create_stmt.relation.schemaname }
  end
end
