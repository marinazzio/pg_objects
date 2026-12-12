# frozen_string_literal: true

require 'bundler/setup'
require 'active_record'
require 'byebug'
require 'faker'
require 'pg_objects'
require 'rspec-parameterized'

require 'dry/configurable/test_interface'

require 'support/db_object_helpers'
require 'support/fixture_helpers'
require 'support/pg_database_helpers'
require 'support/source_helpers'

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = '.rspec_status'

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  include FixtureHelpers
  include SourceHelpers

  config.before(:suite) do
    create_fixtures(:before)
    create_fixtures(:after)
  end

  config.after(:suite) do
    clean_fixtures
  end

  # Specs under spec/pg talk to a real PostgreSQL database and run only when
  # PG_OBJECTS_DATABASE_URL points at one. Each example gets its own schema.
  config.define_derived_metadata(file_path: %r{/spec/pg/}) do |metadata|
    metadata[:pg] = true
  end
  config.filter_run_excluding(:pg) unless PgDatabaseHelpers.enabled?
  config.include PgDatabaseHelpers, :pg

  config.before(:suite) { PgDatabaseHelpers.connect } if PgDatabaseHelpers.enabled?

  config.around(:each, :pg) do |example|
    within_scratch_schema { example.run }
  end
end

class PgObjects::Config
  enable_test_interface
end
