--  The hook payloads and hook output of Codex. `tool_response` is one text
--  and nothing says that a command failed. An edited file is named by the
--  `apply_patch` that wrote it.

with Synapse.Ports.Hook_Dialect;

package Synapse.Harness.Codex.Dialects is

   type Dialect is new Synapse.Ports.Hook_Dialect.Dialect with null record;

   overriding function Read
     (Item : Dialect; Payload : String)
      return Synapse.Ports.Hook_Dialect.Hook_Event;

   overriding function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String)
      return String;

   overriding function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String;

end Synapse.Harness.Codex.Dialects;
