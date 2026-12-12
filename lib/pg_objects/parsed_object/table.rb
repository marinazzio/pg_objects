# frozen_string_literal: true

#
# TABLE object representation
#
class PgObjects::ParsedObject::Table < PgObjects::ParsedObject::Base
  object_kind :relation

  def name
    extract_name { stmt.create_stmt.relation.relname }
  end

  # Column types, functions of defaults, CHECK constraints, generated columns
  # and partition bounds and keys, the tables of REFERENCES, LIKE, INHERITS and
  # PARTITION OF, and the type of a typed table (OF type). A self-referencing
  # foreign key yields a reference to the table itself.
  def references
    extract_name do
      create = stmt.create_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(
        create.table_elts, create.inh_relations, create.partbound, create.partspec, create.of_typename
      )
    end
  end

  private

  def schema
    extract_name { stmt.create_stmt.relation.schemaname }
  end
end
