# frozen_string_literal: true

module DbObjectHelpers
  StubDbObject = Struct.new(
    :name, :full_name, :object_name, :qualified_object_name, :kind, :references, :dependencies, :sql_query, :status,
    :shell_type, keyword_init: true
  ) do
    alias_method :shell_type?, :shell_type
  end

  # Builds an in-memory stand-in for PgObjects::DbObject. The SQL body is the
  # upcased file name, so execution order can be asserted on the bodies.
  def stub_db_object(name, kind: nil, object_name: name, schema: nil, references: [], dependencies: [], shell_type: false) # rubocop:disable Metrics/ParameterLists
    StubDbObject.new(
      name:, kind:, object_name:, references:, dependencies:, shell_type:,
      full_name: "/objects/#{name}.sql",
      qualified_object_name: [schema, object_name].compact.join('.'),
      sql_query: name.upcase,
      status: :new
    )
  end

  def build_reference(kind, name, accepts_shell: false)
    PgObjects::ParsedObject::Reference.new(kind:, name:, accepts_shell:)
  end
end
