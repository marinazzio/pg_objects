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
  # Nothing is detected for a file with +no_auto_dependencies+.
  #
  # A reference that accepts a shell type resolves to the shell type
  # candidates only, when there are any. A base type and its I/O functions
  # (or a range type and its canonical function) refer to each other, and
  # PostgreSQL breaks that cycle with a shell type: since it refuses to create
  # such a function for a type that does not exist even as a shell, a loaded
  # set that creates them always declares the shell type somewhere. A file
  # declaring the shell type itself satisfies such references on its own.
  def detected_dependencies(obj)
    return [] unless config.auto_detect_dependencies
    return [] if obj.no_auto_dependencies?

    obj.references.uniq.flat_map { |reference| resolve_reference(reference, obj) }
  end

  def resolve_reference(reference, referrer)
    candidates = reference_candidates(reference) - [referrer]
    ignored, kept = candidates.partition { |candidate| ignored_edge?(referrer, reference, candidate) }
    log_edge('ignored detected dependency', referrer, reference, ignored) unless ignored.empty?
    log_edge('detected dependency', referrer, reference, kept) unless kept.empty?
    kept
  end

  # Candidates are narrowed to shell types before the referrer is skipped, so
  # a file that declares the shell type itself needs no other file for it.
  def reference_candidates(reference)
    key = [reference.kind, reference.name]
    candidates = @references_index.fetch(key, [])
    return candidates unless reference.accepts_shell

    @shell_types_index.fetch(key, []).then { |shell_types| shell_types.empty? ? candidates : shell_types }
  end

  # An +ignore_dependency+ entry drops the edge when it names the candidate the
  # way +depends_on+ would (file name, path, object name, qualified object
  # name) or names a definition of the candidate the reference resolves to,
  # which covers objects defined by later statements of the candidate file.
  # Entries carry no kind, so they drop the edge whatever kind the referenced
  # object is. Entries matching nothing are skipped silently.
  def ignored_edge?(referrer, reference, candidate)
    referrer.ignored_dependencies.intersect?(object_keys(candidate) + resolved_definition_names(reference, candidate))
  end

  # Every name a definition of +candidate+ that +reference+ resolves to goes
  # by: its name and the names references resolve to it by (its qualified
  # name, and both +name+ and +public.name+ for an unqualified or
  # +public+-qualified object). Candidates come from indexes built from the
  # same keys, so the reference key is always among them.
  def resolved_definition_names(reference, candidate)
    definitions = reference_keys(candidate).fetch([reference.kind, reference.name])
    definitions.flat_map { |definition| [definition.name, *reference_names(definition)] }
  end

  def log_edge(label, referrer, reference, candidates)
    files = candidates.map { |candidate| File.basename(candidate.full_name) }
    files_note = files.size == 1 ? files[0] : "#{files.size} candidates: #{files.join(', ')}"
    logger.debug("#{label} #{referrer.name} -> #{reference.name} (#{files_note})")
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
      object_keys(obj).each { |key| (index[key] ||= []) << obj }
    end
  end

  # Names a +depends_on+ directive may use for +obj+.
  def object_keys(obj)
    [obj.name, obj.full_name, obj.object_name, obj.qualified_object_name].compact.uniq
  end

  # Index for detected references, keyed by [kind, name] so same-named objects
  # of different kinds (a table and a function +foo+) never collide. A file is
  # indexed under every object its statements define, so a reference to an
  # object defined by a later statement of a file resolves to that file, and a
  # file referring to its own objects resolves to itself and is skipped. An
  # object in a named schema is keyed by its qualified name only; an
  # unqualified or +public+-qualified object answers to both +name+ and
  # +public.name+. Other entries of the search_path are not considered.
  # Objects without a kind land under a nil kind, which no reference carries,
  # so they are never matched.
  #
  # A file is also a shell type candidate for a key when every definition of
  # that key in the file is a shell type: a file that declares a shell type
  # and then defines the type fully provides the full type, not only a shell.
  def build_references_index
    @references_index = {}
    @shell_types_index = {}
    objects.each { |obj| index_references(obj) }
  end

  def index_references(obj)
    reference_keys(obj).each do |key, definitions|
      (@references_index[key] ||= []) << obj
      (@shell_types_index[key] ||= []) << obj if definitions.all?(&:shell)
    end
  end

  # Every [kind, name] key the definitions of +obj+ answer to, mapped to the
  # definitions behind it.
  def reference_keys(obj)
    obj.definitions.each_with_object({}) do |definition, keys|
      reference_kinds(definition).product(reference_names(definition)).each { |key| (keys[key] ||= []) << definition }
    end
  end

  # A table, view or materialized view also defines a composite type of the
  # same name (its row type), so relations answer to type references too.
  # Sequences share the +:relation+ kind and answer to type references as
  # well, although they have no row type since PostgreSQL 10: a type and a
  # sequence of the same name are rare, and the extra edge only orders the
  # sequence earlier.
  def reference_kinds(definition)
    definition.kind == :relation ? %i[relation type] : [definition.kind]
  end

  def reference_names(definition)
    public_names = [definition.name, "public.#{definition.name}"]
    public_names.include?(definition.qualified_name) ? public_names : [definition.qualified_name]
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
