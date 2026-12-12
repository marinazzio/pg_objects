# frozen_string_literal: true

require 'pg_query'

##
# Reads directives from SQL-comments
#
#    --!depends_on name_a
#    --!depends_on name_a, name_b, name_c
#    #!depends_on name_a
#
# The directive must start the line (no leading whitespace). Dependencies may
# be listed on one line separated by commas and/or whitespace, or across
# several directive lines.
#
# name_of_dependency: short or full name of object as well as object_name
#
# Automatically detected dependencies are tuned per file with
#
#    --!ignore_dependency name_a, name_b
#    --!no_auto_dependencies
#
# +ignore_dependency+ takes names the same way as +depends_on+ and drops the
# detected dependencies on those objects; +no_auto_dependencies+ takes no names
# and turns detection off for the file. Neither affects +depends_on+.
#
class PgObjects::Parser
  include Import['parsed_object_factory']

  DEPENDS_ON_DIRECTIVE = /\A(?:--|#)!depends_on\s+(.+)/
  IGNORE_DEPENDENCY_DIRECTIVE = /\A(?:--|#)!ignore_dependency\s+(.+)/
  NO_AUTO_DEPENDENCIES_DIRECTIVE = /\A(?:--|#)!no_auto_dependencies(?:\s|\z)/

  def load(source)
    @source = source
    @parsed = nil
    @parsed_object = nil
    @statement_objects = nil
    self
  end

  def fetch_directives
    {
      depends_on: directive_names(DEPENDS_ON_DIRECTIVE),
      ignore_dependency: directive_names(IGNORE_DEPENDENCY_DIRECTIVE),
      no_auto_dependencies: @source.each_line.any?(NO_AUTO_DEPENDENCIES_DIRECTIVE)
    }
  end

  def fetch_object_name
    parsed_object.name
  rescue PgQuery::ParseError, PgObjects::UnknownObjectTypeError
    nil
  end

  def fetch_qualified_object_name
    parsed_object.qualified_name
  rescue PgQuery::ParseError, PgObjects::UnknownObjectTypeError
    nil
  end

  # Kind of reference that resolves to the parsed object (+:relation+,
  # +:function+, +:type+), or nil when it has none or parsing failed.
  def fetch_object_kind
    parsed_object.kind
  rescue PgQuery::ParseError, PgObjects::UnknownObjectTypeError
    nil
  end

  # References detected in every statement of the SQL
  # (PgObjects::ParsedObject::Reference values), each once; empty when parsing
  # failed. A statement that defines a known object contributes the references
  # of that object. Any other statement (+ALTER TABLE+, +GRANT+, +COMMENT ON+,
  # +INSERT+, ...) contributes every relation, function and type named in it
  # the ways PgObjects::ParsedObject::ReferenceCollector recognizes, including
  # the object a +GRANT+, +ALTER FUNCTION+ or +COMMENT ON+ targets.
  def fetch_references
    statement_objects.flat_map do |stmt, object|
      object ? object.references : PgObjects::ParsedObject::ReferenceCollector.collect(stmt)
    end.uniq
  rescue PgQuery::ParseError
    []
  end

  # Objects defined by the statements of the SQL that define a known object
  # (PgObjects::ParsedObject::Definition values), in statement order; empty
  # when parsing failed.
  def fetch_definitions
    statement_objects.filter_map { |_stmt, object| PgObjects::ParsedObject::Definition.of(object) if object }
  rescue PgQuery::ParseError
    []
  end

  private

  # Parse once per loaded source; all fetch_* methods reuse the result and
  # +load+ clears it, so a new source is always reparsed (no stale cache).
  def parsed
    @parsed ||= PgQuery.parse(@source)
  end

  def parsed_object
    @parsed_object ||= parsed_object_factory.create_object(parsed)
  end

  # Every statement node paired with its parsed object, nil for a statement
  # that defines no known object.
  def statement_objects
    @statement_objects ||= parsed.tree.stmts.map do |raw_stmt|
      [raw_stmt.stmt, parsed_object_factory.recognize(raw_stmt.stmt)]
    end
  end

  # Names listed by every line of the source matching +directive+, in order.
  def directive_names(directive)
    @source.each_line.flat_map do |line|
      match = directive.match(line)
      match ? match[1].split(/[\s,]+/).reject(&:empty?) : []
    end
  end
end
