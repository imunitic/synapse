--  The hook payloads and hook output of OpenCode. The plugin writes the
--  payloads: `error` for a command that failed, and `tool_response.stdout`
--  for one that ran.

with Synapse.Ports.Hook_Dialect;

package Synapse.Harness.Opencode.Dialects is

   type Dialect is new Synapse.Ports.Hook_Dialect.Dialect with null record;

   overriding function Read
     (Item : Dialect; Payload : String)
      return Synapse.Ports.Hook_Dialect.Hook_Event;

   overriding function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String)
      return String;

   overriding function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String;

end Synapse.Harness.Opencode.Dialects;
