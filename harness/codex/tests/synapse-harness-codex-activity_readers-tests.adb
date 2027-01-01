with Synapse.Core.Harnesses;
with Synapse.Pipeline.Activities;
with Synapse.Test_Activities;

package body Synapse.Harness.Codex.Activity_Readers.Tests is

   use Synapse.Pipeline.Activities;
   use Synapse.Test_Activities;

   package Harnesses renames Synapse.Core.Harnesses;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Codex_Item (Event, Id, Rest : String) return String
   is ("{""type"":""" & Event & """,""item"":{""id"":""" & Id & """," & Rest
       & "}}" & LF);

   function Codex_Command (Event, Id, Command : String) return String
   is (Codex_Item
         (Event, Id,
          """type"":""command_execution"",""command"":""/bin/zsh -lc '"
          & Command & "'"",""aggregated_output"":"""",""exit_code"":null,"
          & """status"":""in_progress"""));

   function Codex_Line (Event, Item : String) return String is
     ("{""type"":""" & Event & """,""item"":" & Item & "}" & LF);

   procedure Codex_Calls (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Codex);
      Plan : constant String :=
        """type"":""todo_list"",""items"":"
        & "[{""text"":""Build"",""completed"":false}]";
      Tool : constant String :=
        """type"":""mcp_tool_call"",""server"":""docs"",""tool"":""find"","
        & """status"":""in_progress""";
   begin
      Seen.Take ("{""type"":""thread.started"",""thread_id"":""0199""}" & LF);
      Seen.Take (Codex_Item ("item.started", "item_0", Plan));
      Expect_Open (Seen, "", "the plan is no call");
      Seen.Take (Codex_Command ("item.started", "item_1", "just build"));
      Seen.Take (Codex_Item ("item.started", "item_2", Tool));
      Expect_Open (Seen, "running just build", "the oldest of two calls");
      Seen.Take (Codex_Command ("item.completed", "item_1", "just build"));
      Expect_Open
        (Seen, "mcp_tool_call", "a call without an action is its type");
      Seen.Take (Codex_Item ("item.completed", "item_2", Tool));
      Expect_Open (Seen, "", "both calls are completed");
      Expect_Lines (Seen, 6, "every line counts");
   end Codex_Calls;

   procedure Codex_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Codex,
         "{""type"":""thread.started"",""thread_id"":""0199""}" & LF
         & Codex_Line
             ("item.started",
              "{""id"":""item_1"",""type"":""command_execution"","
              & """command"":""/bin/zsh -lc \""sed -n '1,5p' notes.txt\"""","
              & """aggregated_output"":"""",""exit_code"":null,"
              & """status"":""in_progress""}"),
         "running sed -n '1,5p' notes.txt",
         "a command, without the shell it runs in");
      Expect_Action
        (Harnesses.Codex,
         Codex_Line
           ("item.completed",
            "{""id"":""item_2"",""type"":""file_change"",""changes"":"
            & "[{""path"":""/w/result.txt"",""kind"":""add""}],"
            & """status"":""completed""}"),
         "editing /w/result.txt", "a file change edits its first file");
   end Codex_Actions;

   procedure No_Tool_Use_Is_No_Action (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Codex,
         Codex_Line
           ("item.completed",
            "{""id"":""item_0"",""type"":""agent_message"","
            & """text"":""Looking.""}"),
         "", "Codex only said something");
   end No_Tool_Use_Is_No_Action;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Activity_Readers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Codex_Calls'Access, "Codex's calls");
      Register_Routine
        (T, Codex_Actions'Access, "Codex's actions");
      Register_Routine
        (T, No_Tool_Use_Is_No_Action'Access, "No tool use is no action");
   end Register_Tests;

end Synapse.Harness.Codex.Activity_Readers.Tests;
