# frozen_string_literal: true

#
# VIEW object representation
#
class PgObjects::ParsedObject::View < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.view_stmt.view.relname }
  end

  private

  def schema
    extract_name { stmt.view_stmt.view.schemaname }
  end
end
