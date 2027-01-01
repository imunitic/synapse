with Ada.Strings.Unbounded;

with Synapse.Adapters.Hook_Payloads;

package body Synapse.Harness.Opencode.Dialects is

   package Payloads renames Synapse.Adapters.Hook_Payloads;

   overriding function Read
     (Item : Dialect; Payload : String)
      return Synapse.Ports.Hook_Dialect.Hook_Event
   is
      use Ada.Strings.Unbounded;

      Parsed : constant Payloads.Payload := Payloads.Parse (Payload);
      Event  : Synapse.Ports.Hook_Dialect.Hook_Event :=
        Payloads.Shared_Fields (Parsed);
   begin
      Event.Edited_File := Payloads.Named_File (Parsed);
      Event.Result_Text := Payloads.Error_Text (Parsed);
      Event.Failed := Length (Event.Result_Text) > 0;
      if not Event.Failed then
         Event.Result_Text := Payloads.Response_Streams (Parsed);
      end if;
      return Event;
   end Read;

   overriding function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String)
      return String
   is (Payloads.Context_Output (Event_Name, Text));

   overriding function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String
   is (Payloads.Denial_Output (Reason));

end Synapse.Harness.Opencode.Dialects;
