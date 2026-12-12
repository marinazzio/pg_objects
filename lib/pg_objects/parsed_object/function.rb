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

  def name
    extract_name { stmt.create_function_stmt.funcname.last.string.sval }
  end

  # Argument types (the table of a +%TYPE+ argument), functions of argument
  # defaults and the return type, including the columns of RETURNS TABLE. The
  # body is not inspected. In a C or internal function the type references
  # accept a shell type, which breaks the cycle between a type and its I/O or
  # canonical functions.
  def references
    extract_name do
      function = stmt.create_function_stmt
      references = PgObjects::ParsedObject::ReferenceCollector.collect(function.parameters, function.return_type)
      shell_type_language?(function) ? references.map { |reference| accept_shell(reference) } : references
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_function_stmt.funcname) }
  end

  def shell_type_language?(function)
    language = function.options.map(&:def_elem).find { |option| option.defname == 'language' }
    language && SHELL_TYPE_LANGUAGES.include?(language.arg.string.sval.downcase)
  end

  def accept_shell(reference)
    reference.kind == :type ? reference.with(accepts_shell: true) : reference
  end
end
