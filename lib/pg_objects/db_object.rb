# frozen_string_literal: true

##
# Represents DB object as it is described in file
#
# [name]  name of file without extension
# [full_name] full pathname of file
# [object_name] name of function, trigger etc. if it was successfully parsed, otherwise - nil
# [qualified_object_name] schema-qualified object name (+schema.name+) when a schema is
#   present, otherwise same as object_name; nil if parsing failed
# [kind] kind of reference that resolves to the object (+:relation+, +:function+,
#   +:type+, +:operator+), nil when nothing can reference it or parsing failed
# [references] objects referenced by the SQL, detected for automatic dependencies
# [shell_type?] whether the SQL declares a shell type (+CREATE TYPE name;+)
class PgObjects::DbObject
  include Memery

  include Import['parser']

  attr_accessor :status
  attr_reader :full_name, :object_name, :qualified_object_name

  def initialize(path, status = :new, parser:)
    @full_name = path
    @status = status
    @parser = parser
  end

  def create
    parser.load(sql_query)
    @object_name = parser.fetch_object_name
    @qualified_object_name = parser.fetch_qualified_object_name
    @status = :pending

    self
  end

  memoize
  def name
    File.basename(full_name, '.*')
  end

  memoize
  def dependencies
    parser.fetch_directives[:depends_on]
  end

  memoize
  def kind
    parser.fetch_object_kind
  end

  memoize
  def references
    parser.fetch_references
  end

  memoize
  def shell_type?
    parser.fetch_shell_type
  end

  memoize
  def sql_query
    File.read(full_name)
  end
end
