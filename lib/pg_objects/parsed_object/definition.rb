# frozen_string_literal: true

PgObjects::ParsedObject::Definition = Data.define(:kind, :name, :qualified_name)

##
# An object a statement of a file defines, as references can resolve to it.
#
# [kind] kind of reference that resolves to the object (see
#   PgObjects::ParsedObject::Reference::KINDS), nil when nothing can reference it
# [name] object name without schema
# [qualified_name] schema-qualified name (+schema.name+) when a schema is
#   present, otherwise the same as +name+
class PgObjects::ParsedObject::Definition
  # Builds the definition of a parsed object (a PgObjects::ParsedObject::Base).
  def self.of(parsed_object)
    new(kind: parsed_object.kind, name: parsed_object.name, qualified_name: parsed_object.qualified_name)
  end
end
