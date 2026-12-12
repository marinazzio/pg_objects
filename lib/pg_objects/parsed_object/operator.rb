# frozen_string_literal: true

#
# OPERATOR object representation
#
class PgObjects::ParsedObject::Operator < PgObjects::ParsedObject::Base
  object_kind :operator

  OPTION_KINDS = {
    'function' => :function, 'procedure' => :function, 'restrict' => :function, 'join' => :function,
    'leftarg' => :type, 'rightarg' => :type
  }.freeze

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  # The function (+FUNCTION+ or +PROCEDURE+), the +RESTRICT+ and +JOIN+
  # estimators and the argument types. +COMMUTATOR+ and +NEGATOR+ are left out:
  # PostgreSQL creates a missing one as a shell operator, and a pair of
  # operators naming each other would otherwise form a cycle.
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
