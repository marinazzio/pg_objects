# frozen_string_literal: true

#
# MATERIALIZED VIEW object representation
#
class PgObjects::ParsedObject::MaterializedView < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.create_table_as_stmt.into.rel.relname }
  end

  # Relations and functions the query reads; the view itself is not part of
  # the query, so it never references itself.
  def references
    extract_name { PgObjects::ParsedObject::ReferenceCollector.collect(stmt.create_table_as_stmt.query) }
  end

  private

  def schema
    extract_name { stmt.create_table_as_stmt.into.rel.schemaname }
  end
end
