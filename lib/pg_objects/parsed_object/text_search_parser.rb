# frozen_string_literal: true

#
# TEXT SEARCH PARSER object representation
#
class PgObjects::ParsedObject::TextSearchParser < PgObjects::ParsedObject::Base
  OPTION_KINDS = {
    'start' => :function, 'gettoken' => :function, 'end' => :function, 'lextypes' => :function, 'headline' => :function
  }.freeze

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  # The support functions (start, gettoken, end, lextypes, headline).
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
