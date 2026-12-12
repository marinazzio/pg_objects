# frozen_string_literal: true

require_relative 'yaml_configurable'

module PgObjects
  ##
  # Use to set custom configuration:
  #
  #   PgObjects.configure do |config|
  #     # use relative from RAILS_ROOT
  #     config.before_path = 'db/alternate/before'
  #     # or full
  #     config.after_path = '/var/tmp/alternate/after'
  #     config.extensions = ['sql', 'txt']
  #     # suppress non-error output to console
  #     config.silent = true
  #     # order objects by references detected in their SQL as well as by
  #     # --!depends_on directives
  #     config.auto_detect_dependencies = true
  #   end
  #
  # or the equivalent +config/pg_objects.yml+:
  #
  #   directories:
  #     before: db/alternate/before
  #     after: /var/tmp/alternate/after
  #   extensions:
  #     - sql
  #     - txt
  #   silent: true
  #   auto_detect_dependencies: true
  class << self
    def configure
      yield Config.config
    end

    def config
      Config.config
    end
  end

  class Config
    extend Dry::Configurable
    extend YamlConfigurable

    setting :before_path, default: 'db/objects/before'
    setting :after_path, default: 'db/objects/after'
    setting :extensions, default: ['sql']
    setting :silent, default: false

    # Wraps each create_objects run in a database transaction so a failure
    # mid-run rolls back every object created in that run. Set to false to
    # execute statements without a wrapping transaction — required when object
    # files contain statements PostgreSQL rejects inside a transaction block
    # (e.g. CREATE INDEX CONCURRENTLY, VACUUM).
    setting :transactional, default: true

    # Master switch for the Rake hooks. When false, no hooks are installed and
    # objects are created only by invoking db:create_objects:before / :after
    # manually. Default true for backward compatibility.
    setting :auto_hook_migrations, default: true

    # Rake tasks that trigger object creation, mapped to the stages they run.
    # +:before+ creates objects from the "before" folder ahead of the task,
    # +:after+ creates objects from the "after" folder once the task finishes.
    # Override (or empty) this to opt out. db:rollback is intentionally absent
    # (a rollback should not recreate objects).
    setting :hook_tasks, default: {
      'db:migrate' => %i[before after],
      'db:schema:load' => %i[after],
      'db:migrate:redo' => %i[before after]
    }

    # Opt-in detection of dependencies from the objects' SQL. Detected
    # references are resolved leniently: a reference that matches no loaded
    # object (built-ins, migration-owned tables, objects of the other
    # before/after set) is skipped, a self-reference is skipped, and a name
    # matching several objects of the same kind (overloads) depends on all of
    # them. Explicit --!depends_on directives stay strict either way.
    setting :auto_detect_dependencies, default: false

    DEFAULT_YAML_PATH = 'config/pg_objects.yml'

    class << self
      # YAML loading is deferred to the first config access so the path is
      # resolved against Rails.root (when available) instead of the
      # require-time working directory — preloaders like Spring may require
      # the gem before the process chdirs into the app root.
      def config
        ensure_yaml_loaded
        super
      end

      private

      def ensure_yaml_loaded
        return if @yaml_loaded

        @yaml_loaded = true
        load_from_yaml(yaml_config_path)
      end

      def yaml_config_path
        return DEFAULT_YAML_PATH unless defined?(Rails) && Rails.respond_to?(:root) && Rails.root

        Rails.root.join(DEFAULT_YAML_PATH).to_s
      end
    end
  end
end
