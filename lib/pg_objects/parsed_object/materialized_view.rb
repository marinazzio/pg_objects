# frozen_string_literal: true

#
# MATERIALIZED VIEW object representation
#
class PgObjects::ParsedObject::MaterializedView < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.create_table_as_stmt.into.rel.relname }
  end

  private

  def schema
    extract_name { stmt.create_table_as_stmt.into.rel.schemaname }
  end
end
