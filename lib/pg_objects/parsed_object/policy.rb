# frozen_string_literal: true

#
# POLICY object representation
#
class PgObjects::ParsedObject::Policy < PgObjects::ParsedObject::Base
  def name
    extract_name { stmt.create_policy_stmt.policy_name }
  end

  # The relation and the relations and functions of the USING and WITH CHECK
  # expressions. The roles of the TO clause are not objects of this kind.
  def references
    extract_name do
      policy = stmt.create_policy_stmt
      PgObjects::ParsedObject::ReferenceCollector.collect(policy.table, policy.qual, policy.with_check)
    end
  end
end
