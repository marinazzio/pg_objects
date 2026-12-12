# frozen_string_literal: true

#
# FUNCTION object representation
#
class PgObjects::ParsedObject::Function < PgObjects::ParsedObject::Base
  object_kind :function

  def name
    extract_name { stmt.create_function_stmt.funcname.last.string.sval }
  end

  # Argument types (the table of a +%TYPE+ argument), functions of argument
  # defaults and the return type, including the columns of RETURNS TABLE, plus
  # the relations, functions and types of an SQL body.
  #
  # PostgreSQL validates an SQL body when the function is created, so what it
  # uses must exist first. That holds for an SQL-standard body (+BEGIN ATOMIC+
  # or +RETURN+) and for a +LANGUAGE sql+ string body, which is parsed here; a
  # string body that does not parse adds nothing. Bodies in other languages
  # (+plpgsql+, +c+, ...) are only checked when called, so they are ignored.
  # A recursive call references the function itself.
  def references
    extract_name do
      function = stmt.create_function_stmt
      collector = PgObjects::ParsedObject::ReferenceCollector
      collector.collect(function.parameters, function.return_type) | collector.collect(body(function))
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_function_stmt.funcname) }
  end

  def body(function)
    function.sql_body || sql_string_body(function)
  end

  def sql_string_body(function)
    source = option(function, 'as')
    return unless source && sql_language?(function)

    PgQuery.parse(source.list.items.first.string.sval).tree
  rescue PgQuery::ParseError
    nil
  end

  # A string body without a LANGUAGE clause is rejected by PostgreSQL, so it is
  # not treated as SQL.
  def sql_language?(function)
    language = option(function, 'language')
    language ? language.string.sval.casecmp?('sql') : false
  end

  def option(function, option_name)
    function.options.map(&:def_elem).find { |option| option.defname == option_name }&.arg
  end
end
