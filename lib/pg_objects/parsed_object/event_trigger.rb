# frozen_string_literal: true

#
# EVENT TRIGGER object representation
#
class PgObjects::ParsedObject::EventTrigger < PgObjects::ParsedObject::Base
  def name
    extract_name { stmt.create_event_trig_stmt.trigname }
  end

  # The trigger function.
  def references
    extract_name do
      [PgObjects::ParsedObject::ReferenceCollector.name_list_reference(:function, stmt.create_event_trig_stmt.funcname)]
    end
  end
end
