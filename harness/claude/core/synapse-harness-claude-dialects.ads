--  The hook payloads and hook output of Claude Code. A command that failed
--  has its message in `error`; one that ran has `tool_response.stdout` and
--  `.stderr`.

with Synapse.Ports.Hook_Dialect;

package Synapse.Harness.Claude.Dialects is

   type Dialect is new Synapse.Ports.Hook_Dialect.Dialect with null record;

   overriding function Read
     (Item : Dialect; Payload : String)
      return Synapse.Ports.Hook_Dialect.Hook_Event;

   overriding function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String)
      return String;

   overriding function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String;

end Synapse.Harness.Claude.Dialects;
