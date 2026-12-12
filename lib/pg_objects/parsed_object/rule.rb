# frozen_string_literal: true

#
# RULE object representation
#
class PgObjects::ParsedObject::Rule < PgObjects::ParsedObject::Base
  PSEUDO_RELATIONS = %w[new old].freeze

  def name
    extract_name { stmt.rule_stmt.rulename }
  end

  # The relation and the relations and functions of the WHERE condition and
  # the actions. Unqualified +NEW+ and +OLD+ are the rule's pseudo-relations,
  # not references.
  def references
    extract_name do
      rule = stmt.rule_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(rule.relation, rule.where_clause, rule.actions)
                                                 .reject { |reference| pseudo_relation?(reference) }
    end
  end

  private

  def pseudo_relation?(reference)
    reference.kind == :relation && PSEUDO_RELATIONS.include?(reference.name)
  end
end
