# frozen_string_literal: true

#
# INDEX object representation
#
class PgObjects::ParsedObject::Index < PgObjects::ParsedObject::Base
  def name
    extract_name { stmt.index_stmt.idxname }
  end

  # The indexed relation and the functions of index expressions and of the
  # partial-index predicate.
  def references
    extract_name do
      index = stmt.index_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(index.relation, index.index_params, index.where_clause)
    end
  end

  private

  # An index lives in the schema of the table it indexes.
  def schema
    extract_name { stmt.index_stmt.relation.schemaname }
  end
end
