with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents;
with Synapse.Hooks.Common;

--  `after-command`: PostToolUse and PostToolUseFailure of the shell. It gives
--  what the brain has to say to a command and its result, and records which
--  fragments and notes the command opened, and on which fragments it acted.
--  `SYNAPSE_BRAIN_LOOKUP=off` turns only the first of these off. A call of
--  `synapse brain` gets nothing said, and acts on no fragment.
package Synapse.Hooks.After_Command is

   --  Runs the `after-command` hook on the payload on standard input. Harness
   --  is the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  Something a command opened or found.
   type Opening is record
      --  A fragment id, the id of an experience, or a locator.
      Target   : Ada.Strings.Unbounded.Unbounded_String;

      --  As in a Used entry: the search that found it, or "" when it was
      --  opened. "?" when nobody can tell what was searched for.
      Found_By : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  A list of openings.
   package Opening_Vectors is new Ada.Containers.Vectors (Positive, Opening);

   --  What a command opened or found, each target once: the note of
   --  `synapse vault-read <path>`, and what `synapse brain ask` printed. One
   --  that was opened and found counts as opened. None when the command
   --  failed, and no path that holds a variable, because its value is not
   --  known here. For the same reason a search with a variable is "?", and so
   --  are two different searches in one command.
   function Opened_By
     (Result : Common.Tool_Result) return Opening_Vectors.Vector;

end Synapse.Hooks.After_Command;
