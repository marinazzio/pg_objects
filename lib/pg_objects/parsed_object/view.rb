# frozen_string_literal: true

#
# VIEW object representation
#
class PgObjects::ParsedObject::View < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.view_stmt.view.relname }
  end

  # Relations and functions the query reads; the view itself is not part of
  # the query, so it never references itself.
  def references
    extract_name { PgObjects::ParsedObject::ReferenceCollector.collect(stmt.view_stmt.query) }
  end

  private

  def schema
    extract_name { stmt.view_stmt.view.schemaname }
  end
end
