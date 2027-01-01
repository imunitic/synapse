--  What the tests of a harness's activity reader are written with.

with Synapse.Core.Harnesses;
with Synapse.Pipeline.Activities;

package Synapse.Test_Activities is

   LF : constant Character := ASCII.LF;

   --  The open call of T is Text, or there is none when Text is empty.
   procedure Expect_Open
     (T : Synapse.Pipeline.Activities.Tracker; Text, Why : String);

   procedure Expect_Lines
     (T     : Synapse.Pipeline.Activities.Tracker;
      Count : Natural;
      Why   : String);

   --  Lines of Claude's `stream-json` output. Parent is the JSON of
   --  `parent_tool_use_id`: the call of the subagent a line belongs to.

   function Claude_Uses
     (Id, Tool, Input : String; Parent : String := "null") return String;

   function Claude_Runs
     (Id, Command : String; Parent : String := "null") return String;

   function Claude_Result
     (Id, Content : String; Parent : String := "null") return String;

   --  A line of Claude's `stream-json` output: an assistant message that
   --  calls Tool with Input.
   function Claude_Tool (Tool, Input : String) return String;

   --  The last action of a transcript is Expected.
   procedure Expect_Action
     (Harness : Synapse.Core.Harnesses.Harness_Kind;
      Text, Expected, Why : String);

end Synapse.Test_Activities;
