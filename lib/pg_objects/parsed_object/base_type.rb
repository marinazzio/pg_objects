# frozen_string_literal: true

#
# Base (scalar) TYPE object representation (CREATE TYPE with I/O functions or
# a shell CREATE TYPE without attributes) — parsed as a define_stmt.
#
class PgObjects::ParsedObject::BaseType < PgObjects::ParsedObject::Base
  object_kind :type

  OPTION_KINDS = {
    'input' => :function, 'output' => :function, 'receive' => :function, 'send' => :function,
    'typmod_in' => :function, 'typmod_out' => :function, 'analyze' => :function, 'subscript' => :function,
    'element' => :type, 'like' => :type
  }.freeze

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  # A shell type has no definition options.
  def shell_type?
    extract_name { stmt.define_stmt.definition.empty? }
  end

  # The support functions (input, output, receive, send, typmod, analyze,
  # subscript) and the ELEMENT and LIKE types.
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
