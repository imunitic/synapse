with Synapse.Adapters.Hook_Payloads;

package body Synapse.Harness.Codex.Dialects is

   package Payloads renames Synapse.Adapters.Hook_Payloads;

   overriding function Read
     (Item : Dialect; Payload : String)
      return Synapse.Ports.Hook_Dialect.Hook_Event
   is
      Parsed : constant Payloads.Payload := Payloads.Parse (Payload);
      Event  : Synapse.Ports.Hook_Dialect.Hook_Event :=
        Payloads.Shared_Fields (Parsed);
   begin
      Event.Edited_File := Payloads.Patched_File (Parsed);
      Event.Result_Text := Payloads.Response_Text (Parsed);
      return Event;
   end Read;

   overriding function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String)
      return String
   is (Payloads.Context_Output (Event_Name, Text));

   overriding function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String
   is (Payloads.Denial_Output (Reason));

end Synapse.Harness.Codex.Dialects;
