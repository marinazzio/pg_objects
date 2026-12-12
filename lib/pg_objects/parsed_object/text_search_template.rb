# frozen_string_literal: true

#
# TEXT SEARCH TEMPLATE object representation
#
class PgObjects::ParsedObject::TextSearchTemplate < PgObjects::ParsedObject::Base
  OPTION_KINDS = { 'init' => :function, 'lexize' => :function }.freeze

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  # The support functions (init, lexize).
  def references
    extract_name do
      PgObjects::ParsedObject::ReferenceCollector.definition_references(stmt.define_stmt.definition, OPTION_KINDS)
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.define_stmt.defnames) }
  end
end
