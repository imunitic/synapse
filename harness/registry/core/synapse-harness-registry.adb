with Ada.Strings.Unbounded;

with Synapse.Adapters.Hook_Payloads;
with Synapse.Harness.Claude.Dialects;
with Synapse.Harness.Claude.Installers;
with Synapse.Harness.Claude.Model_Calls;
with Synapse.Harness.Claude.Transcripts;
with Synapse.Harness.Codex.Dialects;
with Synapse.Harness.Codex.Installers;
with Synapse.Harness.Codex.Model_Calls;
with Synapse.Harness.Codex.Transcripts;
with Synapse.Harness.Opencode.Dialects;
with Synapse.Harness.Opencode.Installers;
with Synapse.Harness.Opencode.Model_Calls;
with Synapse.Harness.Opencode.Transcripts;

package body Synapse.Harness.Registry is

   package Payloads renames Synapse.Adapters.Hook_Payloads;

   --  The dialect of a hook that no harness is named for.
   package Any is

      type Dialect is new Synapse.Ports.Hook_Dialect.Dialect with null record;

      overriding function Read
        (Item : Dialect; Payload : String)
         return Synapse.Ports.Hook_Dialect.Hook_Event;

      overriding function Context
        (Item : in out Dialect; Payload, Event_Name, Text : String)
         return String;

      overriding function Refusal
        (Item : in out Dialect; Payload, Reason : String) return String;

   end Any;

   package body Any is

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
         if Length (Event.Edited_File) = 0 then
            Event.Edited_File := Payloads.Patched_File (Parsed);
         end if;
         Event.Result_Text := Payloads.Error_Text (Parsed);
         Event.Failed := Length (Event.Result_Text) > 0;
         if not Event.Failed then
            Event.Result_Text := Payloads.Response_Text (Parsed);
            if Length (Event.Result_Text) = 0 then
               Event.Result_Text := Payloads.Response_Streams (Parsed);
            end if;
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

   end Any;

   function Dialect_For
     (Harness : Synapse.Core.Harnesses.Kind_Options.Option)
      return Synapse.Ports.Hook_Dialect.Dialect'Class is
   begin
      if not Harness.Found then
         return Any.Dialect'(null record);
      end if;
      case Harness.Value is
         when Synapse.Core.Harnesses.Claude =>
            return Synapse.Harness.Claude.Dialects.Dialect'(null record);

         when Synapse.Core.Harnesses.Codex =>
            return Synapse.Harness.Codex.Dialects.Dialect'(null record);

         when Synapse.Core.Harnesses.Opencode =>
            return Synapse.Harness.Opencode.Dialects.Dialect'(null record);
      end case;
   end Dialect_For;

   function Installer_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Ports.Installer.Installer'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Synapse.Harness.Claude.Installers.Installer'(null record);

         when Synapse.Core.Harnesses.Codex =>
            return Synapse.Harness.Codex.Installers.Installer'(null record);

         when Synapse.Core.Harnesses.Opencode =>
            return
              Synapse.Harness.Opencode.Installers.Installer'(null record);
      end case;
   end Installer_For;

   function Reader_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Brain.Agents.Transcript_Readers.Reader'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Synapse.Harness.Claude.Transcripts.Reader'(null record);

         when Synapse.Core.Harnesses.Codex =>
            return Synapse.Harness.Codex.Transcripts.Reader'(null record);

         when Synapse.Core.Harnesses.Opencode =>
            return Synapse.Harness.Opencode.Transcripts.Reader'(null record);
      end case;
   end Reader_For;

   function Caller_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Brain.Agents.Model_Callers.Caller'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Synapse.Harness.Claude.Model_Calls.Caller'(null record);

         when Synapse.Core.Harnesses.Codex =>
            return Synapse.Harness.Codex.Model_Calls.Caller'(null record);

         when Synapse.Core.Harnesses.Opencode =>
            return Synapse.Harness.Opencode.Model_Calls.Caller'(null record);
      end case;
   end Caller_For;

end Synapse.Harness.Registry;
