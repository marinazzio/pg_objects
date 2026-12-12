# frozen_string_literal: true

#
# AGGREGATE object representation
#
class PgObjects::ParsedObject::Aggregate < PgObjects::ParsedObject::Base
  object_kind :function

  OPTION_KINDS = {
    'sfunc' => :function, 'finalfunc' => :function, 'combinefunc' => :function, 'serialfunc' => :function,
    'deserialfunc' => :function, 'msfunc' => :function, 'minvfunc' => :function, 'mfinalfunc' => :function,
    'stype' => :type, 'mstype' => :type, 'basetype' => :type, 'sortop' => :operator
  }.freeze

  def name
    extract_name { stmt.define_stmt.defnames.last.string.sval }
  end

  # The argument types (+BASETYPE+ in the old-style syntax), the support
  # functions, the state types and the sort operator. +INITCOND+ is a string.
  def references
    extract_name do
      aggregate = stmt.define_stmt
      collector = PgObjects::ParsedObject::ReferenceCollector
      collector.collect(aggregate.args) | collector.definition_references(aggregate.definition, OPTION_KINDS)
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.define_stmt.defnames) }
  end
end
