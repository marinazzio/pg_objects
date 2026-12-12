# frozen_string_literal: true

#
# DOMAIN object representation (CREATE DOMAIN)
#
class PgObjects::ParsedObject::Domain < PgObjects::ParsedObject::Base
  object_kind :type

  def name
    extract_name { stmt.create_domain_stmt.domainname.last.string.sval }
  end

  # The base type (its element type for an array) and the functions of the
  # DEFAULT and CHECK constraints.
  def references
    extract_name do
      domain = stmt.create_domain_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(domain.type_name, domain.constraints)
    end
  end

  private

  def schema
    extract_name { qualifier(stmt.create_domain_stmt.domainname) }
  end
end
