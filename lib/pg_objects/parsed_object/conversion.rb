# frozen_string_literal: true

#
# CONVERSION object representation
#
class PgObjects::ParsedObject::Conversion < PgObjects::ParsedObject::Base
  def name
    extract_name { stmt.create_conversion_stmt.conversion_name.last.string.sval }
  end

  # The conversion function.
  def references
    extract_name do
      [PgObjects::ParsedObject::ReferenceCollector.name_list_reference(:function, stmt.create_conversion_stmt.func_name)]
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_conversion_stmt.conversion_name) }
  end
end
