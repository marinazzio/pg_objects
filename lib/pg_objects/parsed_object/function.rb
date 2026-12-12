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
  # defaults and the return type, including the columns of RETURNS TABLE. The
  # body is not inspected.
  def references
    extract_name do
      function = stmt.create_function_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(function.parameters, function.return_type)
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_function_stmt.funcname) }
  end
end
