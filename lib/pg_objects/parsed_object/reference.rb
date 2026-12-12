# frozen_string_literal: true

PgObjects::ParsedObject::Reference = Data.define(:kind, :name)

##
# An object a parsed statement refers to, as detected in its SQL.
#
# [kind] what the reference points at: +:relation+ (table, view, materialized
#   view, sequence), +:function+ (function, aggregate), +:type+ (composite,
#   base, enum, range type or domain) or +:operator+
# [name] referenced name, schema-qualified (+schema.name+) when the SQL
#   qualifies it, otherwise bare
class PgObjects::ParsedObject::Reference
  KINDS = %i[relation function type operator].freeze

  # Builds a reference from a name and an optional schema; a nil or empty
  # schema (pg_query reports a missing schema as "") yields a bare name.
  def self.build(kind, name, schema: nil)
    new(kind:, name: schema.to_s.empty? ? name : "#{schema}.#{name}")
  end

  def initialize(kind:, name:)
    raise ArgumentError, "unknown reference kind: #{kind.inspect}" unless KINDS.include?(kind)

    super
  end
end
