# frozen_string_literal: true

#
# TRIGGER object representation
#
class PgObjects::ParsedObject::Trigger < PgObjects::ParsedObject::Base
  def name
    extract_name { stmt.create_trig_stmt.trigname }
  end

  # The relation (and, for a constraint trigger, the referenced relation), the
  # trigger function of EXECUTE FUNCTION / EXECUTE PROCEDURE and the functions
  # of the WHEN condition.
  def references
    extract_name do
      trigger = stmt.create_trig_stmt
      [
        *PgObjects::ParsedObject::ReferenceCollector.collect(trigger),
        PgObjects::ParsedObject::ReferenceCollector.name_list_reference(:function, trigger.funcname)
      ]
    end
  end
end
