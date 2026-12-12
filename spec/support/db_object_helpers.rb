# frozen_string_literal: true

module DbObjectHelpers
  StubDbObject = Struct.new(
    :name, :full_name, :object_name, :qualified_object_name, :kind, :references, :dependencies, :sql_query, :status,
    keyword_init: true
  )

  # Builds an in-memory stand-in for PgObjects::DbObject. The SQL body is the
  # upcased file name, so execution order can be asserted on the bodies.
  def stub_db_object(name, kind: nil, object_name: name, schema: nil, references: [], dependencies: []) # rubocop:disable Metrics/ParameterLists
    StubDbObject.new(
      name:, kind:, object_name:, references:, dependencies:,
      full_name: "/objects/#{name}.sql",
      qualified_object_name: [schema, object_name].compact.join('.'),
      sql_query: name.upcase,
      status: :new
    )
  end

  def build_reference(kind, name)
    PgObjects::ParsedObject::Reference.new(kind:, name:)
  end
end
