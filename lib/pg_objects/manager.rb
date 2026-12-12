# frozen_string_literal: true

##
# Manages process to create objects
#
# Usage (dependencies are auto-injected, keyword overrides optional):
#
#   Manager.new.load_files(:before).create_objects
#
# or
#
#   Manager.new(config: custom_config, logger: custom_logger).load_files(:after).create_objects
#
# Pass +connection:+ to run against a specific database connection instead of
# the global one (Rails 6+ multi-DB):
#
#   Manager.new(connection: AnimalsRecord.connection).load_files(:before).create_objects
class PgObjects::Manager
  include Import['db_object_factory', 'config', 'logger']

  def initialize(connection: nil, **deps)
    super(**deps)
    @connection = connection
  end

  ##
  # event: +:before+ or +:after+
  #
  # used to reference configuration settings +before_path+ and +after_path+
  #
  # Resets the object list before loading, so each call reflects only the
  # files for the given event.
  def load_files(event)
    validate_workability

    objects.clear
    dir = config.send "#{event}_path"
    Dir[File.join(dir, '**', "*.{#{config.extensions.join(',')}}")].each do |path|
      objects << db_object_factory.create_instance(path)
    end

    self
  end

  def create_objects
    build_objects_index
    build_references_index if config.auto_detect_dependencies
    within_transaction { objects.each { |obj| create_object(obj) } }
  end

  def objects
    @objects ||= []
  end

  private

  def connection
    @connection || ActiveRecord::Base.connection
  end

  def validate_workability
    raise PgObjects::UnsupportedAdapterError if connection.adapter_name != 'PostgreSQL'
  end

  def within_transaction(&)
    return yield unless config.transactional

    connection.transaction(&)
  end

  def create_object(obj, stack = [])
    return if obj.status == :done
    raise PgObjects::CyclicDependencyError, cycle_path(obj, stack) if obj.status == :processing

    obj.status = :processing

    create_dependencies(obj, stack + [obj.name])

    logger.write("creating #{obj.name}")
    connection.execute(obj.sql_query)

    obj.status = :done
  end

  def create_dependencies(obj, stack)
    obj.dependencies.each { |dep_name| create_object(find_object(dep_name, obj), stack) }
    detected_dependencies(obj).each { |dep| create_object(dep, stack) }
  end

  # Objects the SQL of +obj+ refers to, resolved leniently: unmatched
  # references and self-references are skipped, ambiguous ones yield every
  # candidate. Objects of the other before/after set are never loaded
  # together with +obj+, so references to them are unmatched as well.
  #
  # A reference that accepts a shell type resolves to the shell type
  # candidates only, when there are any. A base type and its I/O functions
  # (or a range type and its canonical function) refer to each other, and
  # PostgreSQL breaks that cycle with a shell type: since it refuses to create
  # such a function for a type that does not exist even as a shell, a loaded
  # set that creates them always declares the shell type somewhere.
  def detected_dependencies(obj)
    return [] unless config.auto_detect_dependencies

    obj.references.uniq.flat_map { |reference| resolve_reference(reference, obj) }
  end

  def resolve_reference(reference, referrer)
    candidates = @references_index.fetch([reference.kind, reference.name], []) - [referrer]
    candidates = prefer_shell_types(candidates) if reference.accepts_shell
    log_detected_edge(referrer, reference, candidates) unless candidates.empty?
    candidates
  end

  def prefer_shell_types(candidates)
    shell_types = candidates.select(&:shell_type?)
    shell_types.empty? ? candidates : shell_types
  end

  def log_detected_edge(referrer, reference, candidates)
    files = candidates.map { |candidate| File.basename(candidate.full_name) }
    files_note = files.size == 1 ? files[0] : "#{files.size} candidates: #{files.join(', ')}"
    logger.debug("detected dependency #{referrer.name} -> #{reference.name} (#{files_note})")
  end

  # Resolution chain that closed the cycle: from the first occurrence of the
  # revisited object down to the point of revisit, closed with the object
  # itself (e.g. ["a", "b", "a"]).
  def cycle_path(obj, stack)
    first_seen = stack.index(obj.name)
    (first_seen ? stack[first_seen..] : stack) + [obj.name]
  end

  def build_objects_index
    @objects_index = objects.each_with_object({}) do |obj, index|
      [obj.name, obj.full_name, obj.object_name, obj.qualified_object_name].compact.uniq.each do |key|
        (index[key] ||= []) << obj
      end
    end
  end

  # Index for detected references, keyed by [kind, name] so same-named objects
  # of different kinds (a table and a function +foo+) never collide. An object
  # in a named schema is keyed by its qualified name only; an unqualified or
  # +public+-qualified object answers to both +name+ and +public.name+. Other
  # entries of the search_path are not considered. Objects without a kind land
  # under a nil kind, which no reference carries, so they are never matched.
  def build_references_index
    @references_index = objects.each_with_object({}) do |obj, index|
      reference_kinds(obj).product(reference_names(obj)).each { |key| (index[key] ||= []) << obj }
    end
  end

  # A table, view or materialized view also defines a composite type of the
  # same name (its row type), so relations answer to type references too.
  # Sequences share the +:relation+ kind and answer to type references as
  # well, although they have no row type since PostgreSQL 10: a type and a
  # sequence of the same name are rare, and the extra edge only orders the
  # sequence earlier.
  def reference_kinds(obj)
    obj.kind == :relation ? %i[relation type] : [obj.kind]
  end

  def reference_names(obj)
    public_names = [obj.object_name, "public.#{obj.object_name}"]
    public_names.include?(obj.qualified_object_name) ? public_names : [obj.qualified_object_name]
  end

  def find_object(dep_name, referrer = nil)
    result = @objects_index[dep_name] || []

    raise ambiguous_error(dep_name, result, referrer) if result.size > 1
    raise PgObjects::DependencyNotExistError.new(dep_name, referrer: referrer&.full_name) if result.empty?

    result[0]
  end

  def ambiguous_error(dep_name, result, referrer)
    PgObjects::AmbiguousDependencyError.new(
      dep_name,
      candidates: result.map(&:full_name),
      referrer: referrer&.full_name
    )
  end
end
