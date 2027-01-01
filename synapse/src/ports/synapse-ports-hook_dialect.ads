--  How a harness writes what a hook is told, and how it reads the answer.

with Ada.Strings.Unbounded;

package Synapse.Ports.Hook_Dialect is

   use Ada.Strings.Unbounded;

   --  A hook's payload, the same for every harness. A text that the payload
   --  does not give is "".
   type Hook_Event is record
      --  The harness's id of the session.
      Session : Unbounded_String;

      --  The working directory of the session.
      Directory : Unbounded_String;

      Prompt : Unbounded_String;

      --  The shell command, its output and error together, and whether the
      --  harness says that it failed.
      Command     : Unbounded_String;
      Result_Text : Unbounded_String;

      --  The file a mutating tool touched.
      Edited_File : Unbounded_String;

      --  Why the session starts, such as `clear`.
      Start_Source : Unbounded_String;

      Transcript_Path : Unbounded_String;

      --  The hook event, as the harness names it.
      Event_Name : Unbounded_String;

      Failed, Subagent : Boolean := False;
   end record;

   --  One harness's payloads and output.
   type Dialect is interface;

   --  The record Payload says. An empty or damaged payload, or one that is
   --  not an object, is a record with no fields.
   function Read (Item : Dialect; Payload : String) return Hook_Event
      is abstract;

   --  What the hook prints to give Text to the agent at Event_Name, or to
   --  stop the command it was asked about with Reason. Payload is the one
   --  that is being answered.
   function Context
     (Item : in out Dialect; Payload, Event_Name, Text : String) return String
      is abstract;
   function Refusal
     (Item : in out Dialect; Payload, Reason : String) return String
      is abstract;

end Synapse.Ports.Hook_Dialect;
