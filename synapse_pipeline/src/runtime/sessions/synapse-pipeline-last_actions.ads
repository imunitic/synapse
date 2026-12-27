with Synapse.Core.JSON;
with Synapse.Pipeline.Harnesses;

--  What an agent did last, read from the transcript its harness writes while
--  a step runs headless, as a short text for a person watching the run:
--
--  * a command it runs: `running <command>`;
--  * a file it edits or writes: `editing <path>`;
--  * a file it reads: `reading <path>`;
--  * any other tool: the tool's name.
--
--  Claude's `tool_use` blocks, Codex's `command_execution` and `file_change`
--  items and OpenCode's `tool_use` parts are read. Pure, so each harness is
--  covered with lines it really writes.

package Synapse.Pipeline.Last_Actions is

   --  The JSON values calls are read from.
   package JSON renames Synapse.Core.JSON;

   --  The most characters an action is given; a longer one is cut and ends
   --  in `...`.
   Most : constant := 60;

   --  The last action in Text, the transcript of a session of Harness as
   --  read so far, or empty when it holds none. A line still being written
   --  is ignored, and a line break in a command reads as a space.
   function Of_Transcript
     (Harness : Harnesses.Harness_Kind; Text : String) return String;

   --  The action of one call, cut and on one line as above: a block of a
   --  message for Claude, an item for Codex, the part of a `tool_use` line
   --  for OpenCode. Empty when Call is no tool use, or an item of Codex that
   --  neither runs a command nor changes a file.
   function Of_Call
     (Harness : Harnesses.Harness_Kind; Call : JSON.Value) return String;

   --  Text on one line and cut to Most characters.
   function Short_Line (Text : String) return String;

end Synapse.Pipeline.Last_Actions;
