--  The shapes hook payloads and hook output are made of, for the dialects to
--  put together.

with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Ports.Hook_Dialect;

package Synapse.Adapters.Hook_Payloads is

   use Ada.Strings.Unbounded;

   --  A parsed payload. Every field of it is optional.
   type Payload is private;

   --  An empty or damaged text, or one that is not an object, is a payload
   --  with no fields.
   function Parse (Text : String) return Payload;

   --  A record of the fields every harness names the same way: `session_id`,
   --  `cwd`, `prompt`, `tool_input.command`, `source`, `transcript_path`,
   --  `hook_event_name`, and a subagent when there is an `agent_id`.
   function Shared_Fields
     (P : Payload) return Synapse.Ports.Hook_Dialect.Hook_Event;

   --  `tool_input.file_path`, else `tool_response.filePath`.
   function Named_File (P : Payload) return Unbounded_String;

   --  The first `*** Update File:`, else `*** Add File:`, line of an
   --  `apply_patch` in `tool_input.command`, made absolute against `cwd`.
   function Patched_File (P : Payload) return Unbounded_String;

   --  `error`.
   function Error_Text (P : Payload) return Unbounded_String;

   --  `tool_response` when it is one text.
   function Response_Text (P : Payload) return Unbounded_String;

   --  `tool_response.stdout` and `.stderr`, each on lines of its own.
   function Response_Streams (P : Payload) return Unbounded_String;

   --  `{"hookSpecificOutput":{"hookEventName":Event_Name,
   --  "additionalContext":Text}}` on a line.
   function Context_Output (Event_Name, Text : String) return String;

   --  The `permissionDecision` "deny" of a PreToolUse hook, on a line.
   function Denial_Output (Reason : String) return String;

   --  A JSON string literal, written here and not by a serializer: the
   --  escaping is what has to be right.
   function Json_String (Text : String) return String;

private

   type Payload is record
      Present : Boolean := False;
      Root    : Synapse.Core.JSON.Value;
   end record;

end Synapse.Adapters.Hook_Payloads;
