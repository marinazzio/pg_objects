# frozen_string_literal: true

module DbObjectHelpers
  StubDbObject = Struct.new(
    :name, :full_name, :object_name, :qualified_object_name, :kind, :references, :dependencies, :sql_query, :status,
    :extra_definitions, :ignored_dependencies, :no_auto_dependencies,
    keyword_init: true
  ) do
    alias_method :no_auto_dependencies?, :no_auto_dependencies

    # The object named by the stub's own kind and names, followed by the
    # objects defined by further statements of the same file.
    def definitions
      own = PgObjects::ParsedObject::Definition.new(kind:, name: object_name, qualified_name: qualified_object_name)
      [own, *extra_definitions]
    end
  end

  # Builds an in-memory stand-in for PgObjects::DbObject. The SQL body is the
  # upcased file name, so execution order can be asserted on the bodies.
  def stub_db_object(name, kind: nil, object_name: name, schema: nil, references: [], dependencies: [], extra_definitions: [], # rubocop:disable Metrics/ParameterLists
                     ignored_dependencies: [], no_auto_dependencies: false)
    StubDbObject.new(
      name:, kind:, object_name:, references:, dependencies:, extra_definitions:, ignored_dependencies:, no_auto_dependencies:,
      full_name: "/objects/#{name}.sql",
      qualified_object_name: [schema, object_name].compact.join('.'),
      sql_query: name.upcase,
      status: :new
    )
  end

  def build_reference(kind, name)
    PgObjects::ParsedObject::Reference.new(kind:, name:)
  end

  def build_definition(kind, name, qualified_name = name)
    PgObjects::ParsedObject::Definition.new(kind:, name:, qualified_name:)
  end
end
