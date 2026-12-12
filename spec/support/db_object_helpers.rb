# frozen_string_literal: true

module DbObjectHelpers
  StubDbObject = Struct.new(
    :name, :full_name, :object_name, :qualified_object_name, :kind, :references, :dependencies, :sql_query, :status,
    :extra_definitions, :shell_type, :ignored_dependencies, :no_auto_dependencies,
    keyword_init: true
  ) do
    alias_method :no_auto_dependencies?, :no_auto_dependencies

    # The object named by the stub's own kind and names (a shell type when
    # +shell_type+ is set), followed by the objects defined by further
    # statements of the same file.
    def definitions
      own = PgObjects::ParsedObject::Definition.new(
        kind:, name: object_name, qualified_name: qualified_object_name, shell: shell_type
      )
      [own, *extra_definitions]
    end
  end

  # Builds an in-memory stand-in for PgObjects::DbObject. The SQL body is the
  # upcased file name, so execution order can be asserted on the bodies.
  def stub_db_object( # rubocop:disable Metrics/ParameterLists
    name, kind: nil, object_name: name, schema: nil, references: [], dependencies: [], extra_definitions: [], shell_type: false,
    ignored_dependencies: [], no_auto_dependencies: false
  )
    StubDbObject.new(
      name:, kind:, object_name:, references:, dependencies:, extra_definitions:, shell_type:, ignored_dependencies:,
      no_auto_dependencies:,
      full_name: "/objects/#{name}.sql",
      qualified_object_name: [schema, object_name].compact.join('.'),
      sql_query: name.upcase,
      status: :new
    )
  end

  def build_reference(kind, name, accepts_shell: false)
    PgObjects::ParsedObject::Reference.new(kind:, name:, accepts_shell:)
  end

  def build_definition(kind, name, qualified_name = name, shell: false)
    PgObjects::ParsedObject::Definition.new(kind:, name:, qualified_name:, shell:)
  end
end
