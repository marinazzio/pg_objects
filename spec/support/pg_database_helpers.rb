# frozen_string_literal: true

require 'securerandom'

# Access to the scratch PostgreSQL database used by the specs under spec/pg.
# Those specs run only when PG_OBJECTS_DATABASE_URL is set; the connection is
# opened lazily, so loading this file needs no database.
module PgDatabaseHelpers
  DATABASE_URL = ENV.fetch('PG_OBJECTS_DATABASE_URL', nil)

  # Holds its own connection pool, so ActiveRecord::Base, which other specs
  # stub, stays untouched.
  class ScratchRecord < ActiveRecord::Base
    self.abstract_class = true
  end

  def self.enabled?
    !DATABASE_URL.nil?
  end

  def self.connect
    ScratchRecord.establish_connection(DATABASE_URL)
  end

  def scratch_connection
    ScratchRecord.connection
  end

  def server_version_num
    scratch_connection.select_value('SHOW server_version_num').to_i
  end

  # Runs the block with a fresh schema as the only entry of the search_path,
  # so unqualified objects created by the example land there, and drops the
  # schema with everything in it afterwards. SQL-language function bodies are
  # validated on creation, as they are by default.
  def within_scratch_schema
    schema = "spec_pg_objects_#{SecureRandom.hex(4)}"
    scratch_connection.execute("CREATE SCHEMA #{schema}")
    scratch_connection.schema_search_path = schema
    scratch_connection.execute('SET check_function_bodies = on')
    yield
  ensure
    scratch_connection.schema_search_path = 'public'
    scratch_connection.execute("DROP SCHEMA IF EXISTS #{schema} CASCADE")
  end
end
