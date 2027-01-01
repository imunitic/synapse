with AUnit.Assertions;

with Synapse.Core.Harnesses;
with Synapse.Pipeline.Activities;
with Synapse.Test_Activities;

package body Synapse.Harness.Opencode.Activity_Readers.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Activities;
   use Synapse.Test_Activities;

   package Harnesses renames Synapse.Core.Harnesses;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Opencode_Tool (Tool, Input : String) return String is
     ("{""type"":""tool_use"",""timestamp"":1765500000000,"
      & """sessionID"":""ses_01"",""part"":{""id"":""prt_01"","
      & """sessionID"":""ses_01"",""messageID"":""msg_01"","
      & """type"":""tool"",""callID"":""call_01"",""tool"":""" & Tool
      & """,""state"":{""status"":""completed"",""input"":" & Input
      & ",""output"":""ok""}}}" & LF);

   procedure Opencode_Shows_No_Calls (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Opencode);
   begin
      Seen.Take
        ("{""type"":""tool_use"",""timestamp"":1765500000000,"
         & """sessionID"":""ses_01"",""part"":{""id"":""prt_01"","
         & """type"":""tool"",""callID"":""call_01"",""tool"":""bash"","
         & """state"":{""status"":""completed"",""input"":"
         & "{""command"":""sleep 15""},""output"":""""}}}" & LF);
      Expect_Open (Seen, "", "a call is printed with its result");
      Expect_Lines (Seen, 1, "its line counts");
      Assert
        (not Synapse.Pipeline.Activities.Shows_Calls (Harnesses.Opencode),
         "a call is not printed when it begins");
   end Opencode_Shows_No_Calls;

   procedure Opencode_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Opencode,
         Opencode_Tool ("bash", "{""command"":""git status""}"),
         "running git status", "bash runs its command");
      Expect_Action
        (Harnesses.Opencode,
         Opencode_Tool ("edit", "{""filePath"":""/w/a.ts""}"),
         "editing /w/a.ts", "edit edits its file");
      Expect_Action
        (Harnesses.Opencode,
         Opencode_Tool ("write", "{""filePath"":""/w/b.ts""}"),
         "editing /w/b.ts", "write edits its file");
      Expect_Action
        (Harnesses.Opencode,
         Opencode_Tool ("read", "{""filePath"":""/w/c.ts""}"),
         "reading /w/c.ts", "read reads its file");
      Expect_Action
        (Harnesses.Opencode,
         Opencode_Tool ("glob", "{""pattern"":""*.ts""}"), "glob",
         "any other tool is its name");
   end Opencode_Actions;

   procedure No_Tool_Use_Is_No_Action (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Opencode,
         "{""type"":""text"",""sessionID"":""ses_01"",""part"":"
         & "{""type"":""text"",""text"":""Hi""}}" & LF,
         "", "OpenCode only said something");
   end No_Tool_Use_Is_No_Action;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Activity_Readers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Opencode_Shows_No_Calls'Access, "OpenCode shows no calls");
      Register_Routine
        (T, Opencode_Actions'Access, "OpenCode's actions");
      Register_Routine
        (T, No_Tool_Use_Is_No_Action'Access, "No tool use is no action");
   end Register_Tests;

end Synapse.Harness.Opencode.Activity_Readers.Tests;
