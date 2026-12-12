# frozen_string_literal: true

#
# FUNCTION object representation
#
class PgObjects::ParsedObject::Function < PgObjects::ParsedObject::Base
  object_kind :function

  # Languages whose functions may take or return a shell type. PostgreSQL
  # rejects a shell type in the signature of an SQL function, and the other
  # procedural languages reject it as a pseudo-type, so only these can be the
  # I/O functions of a base type or the canonical function of a range type.
  SHELL_TYPE_LANGUAGES = %w[c internal].freeze

  # PostgreSQL only parses, without analysing, a +LANGUAGE sql+ string body when
  # an argument has one of these types, so what the body uses need not exist.
  POLYMORPHIC_TYPES = %w[
    anyelement anyarray anynonarray anyenum anyrange anymultirange
    anycompatible anycompatiblearray anycompatiblenonarray anycompatiblerange anycompatiblemultirange
  ].freeze

  # Parameter modes that are arguments of the function. OUT and TABLE
  # parameters are part of the result.
  ARGUMENT_MODES = %i[FUNC_PARAM_IN FUNC_PARAM_INOUT FUNC_PARAM_VARIADIC FUNC_PARAM_DEFAULT].freeze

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
  # string body that does not parse adds nothing, nor does one of a function
  # with a polymorphic argument, which PostgreSQL does not analyse. Bodies in other languages
  # (+plpgsql+, +c+, ...) are only checked when called, so they are ignored.
  # A recursive call references the function itself.
  #
  # In a C or internal function the signature type references accept a shell
  # type, which breaks the cycle between a type and its I/O or canonical
  # functions. Body references never accept one.
  def references
    extract_name do
      function = stmt.create_function_stmt
      collector = PgObjects::ParsedObject::ReferenceCollector
      signature_references(function) | collector.collect(body(function))
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_function_stmt.funcname) }
  end

  def signature_references(function)
    references = PgObjects::ParsedObject::ReferenceCollector.collect(function.parameters, function.return_type)
    shell_type_language?(function) ? references.map { |reference| accept_shell(reference) } : references
  end

  def body(function)
    function.sql_body || sql_string_body(function)
  end

  def sql_string_body(function)
    source = option(function, 'as')
    return unless source && sql_language?(function) && !polymorphic_argument?(function)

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

  def polymorphic_argument?(function)
    function.parameters.map(&:function_parameter).any? do |parameter|
      type = parameter.arg_type
      ARGUMENT_MODES.include?(parameter.mode) && !type.pct_type && POLYMORPHIC_TYPES.include?(type.names.last.string.sval)
    end
  end

  def option(function, option_name)
    function.options.map(&:def_elem).find { |option| option.defname == option_name }&.arg
  end

  def shell_type_language?(function)
    language = option(function, 'language')
    language ? SHELL_TYPE_LANGUAGES.include?(language.string.sval.downcase) : false
  end

  def accept_shell(reference)
    reference.kind == :type ? reference.with(accepts_shell: true) : reference
  end
end
