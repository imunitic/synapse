with Synapse.Core.Harnesses;
with Synapse.Pipeline.Activities;
with Synapse.Test_Activities;

package body Synapse.Harness.Claude.Activity_Readers.Tests is

   use Synapse.Pipeline.Activities;
   use Synapse.Test_Activities;

   package Harnesses renames Synapse.Core.Harnesses;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Claude_Said : constant String :=
     "{""type"":""assistant"",""message"":{""id"":""msg_02"","
     & """content"":[{""type"":""text"",""text"":""Done.""}],"
     & """stop_reason"":""end_turn""},""session_id"":""5f0e""}" & LF;

   Claude_Told : constant String :=
     "{""type"":""system"",""subtype"":""init"",""session_id"":""5f0e""}" & LF
     & "{""type"":""assistant"",""message"":{""id"":""msg_02"","
     & """content"":[{""type"":""text"",""text"":""Done.""}],"
     & """stop_reason"":""end_turn""},""session_id"":""5f0e""}" & LF;

   function Claude_Task_Started
     (Id, Caller, Description : String) return String
   is ("{""type"":""system"",""subtype"":""task_started"",""task_id"":"""
       & Id & """,""tool_use_id"":""" & Caller & """,""description"":"""
       & Description & """,""is_backgrounded"":true,"
       & """task_type"":""local_bash"",""session_id"":""5f0e""}" & LF);

   function Claude_Task_Ended (Id, Caller : String) return String
   is ("{""type"":""system"",""subtype"":""task_notification"",""task_id"":"""
       & Id & """,""tool_use_id"":""" & Caller
       & """,""status"":""completed"",""output_file"":"""","
       & """summary"":""done"",""duration_ms"":304503,"
       & """session_id"":""5f0e""}" & LF);

   function Claude_Heartbeat (Caller : String) return String
   is ("{""type"":""tool_progress"",""tool_use_id"":""" & Caller
       & "-heartbeat-0"",""tool_name"":""Bash"",""parent_tool_use_id"":"""
       & Caller & """,""elapsed_time_seconds"":30,""heartbeat"":true,"
       & """session_id"":""5f0e""}" & LF);

   procedure Claude_Calls (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Claude);
   begin
      Expect_Open (Seen, "", "nothing was printed yet");
      Seen.Take (Claude_Said);
      Expect_Open (Seen, "", "a text is no call");
      Seen.Take (Claude_Runs ("toolu_01", "just test"));
      Expect_Open (Seen, "running just test", "a command has begun");
      Seen.Take (Claude_Uses ("toolu_02", "Grep", "{""pattern"":""x""}"));
      Expect_Open (Seen, "running just test", "the oldest of two calls");
      Seen.Take (Claude_Result ("toolu_01", "ok"));
      Expect_Open (Seen, "Grep", "the second call has no result yet");
      Seen.Take (Claude_Result ("toolu_02", "ok"));
      Expect_Open (Seen, "", "both calls have their results");
      Expect_Lines (Seen, 5, "every line counts");
   end Claude_Calls;

   procedure Claude_Background_Task (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Claude);
   begin
      Seen.Take (Claude_Runs ("toolu_01", "just acceptance"));
      Seen.Take
        (Claude_Task_Started ("bzomxb0sd", "toolu_01", "Run the suite"));
      Seen.Take
        (Claude_Result
           ("toolu_01", "Command running in background with ID: bzomxb0sd"));
      Expect_Open
        (Seen, "running just acceptance",
         "a command in the background runs on after its result");
      Seen.Take (Claude_Task_Ended ("bzomxb0sd", "toolu_01"));
      Expect_Open (Seen, "", "the task has ended");
      Seen.Take (Claude_Task_Started ("b071cii9z", "toolu_09", "Run\nit"));
      Expect_Open
        (Seen, "Run it", "a task of an unknown call is its description");
   end Claude_Background_Task;

   procedure Claude_Subagent (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen   : Synapse.Pipeline.Activities.Tracker (Harnesses.Claude);
      Parent : constant String := """toolu_01""";
   begin
      Seen.Take
        (Claude_Uses
           ("toolu_01", "Agent",
            "{""description"":""Review"",""prompt"":""Review it""}"));
      Seen.Take (Claude_Runs ("toolu_02", "git diff", Parent));
      Expect_Open (Seen, "Agent", "the subagent is the oldest call");
      Seen.Take (Claude_Result ("toolu_02", "ok", Parent));
      Expect_Open (Seen, "Agent", "the subagent is still at work");
      Expect_Lines (Seen, 3, "the lines of a subagent count");
      Seen.Take (Claude_Result ("toolu_01", "No findings"));
      Expect_Open (Seen, "", "the subagent has ended");
   end Claude_Subagent;

   procedure A_Heartbeat_Is_No_Output (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Claude);
   begin
      Seen.Take (Claude_Runs ("toolu_01", "just test"));
      Seen.Take (Claude_Heartbeat ("toolu_01"));
      Seen.Take (Claude_Heartbeat ("toolu_01"));
      Expect_Lines (Seen, 1, "only the call counts");
      Expect_Open
        (Seen, "running just test", "a heartbeat does not end the call");
      Seen.Take
        ("{""type"":""tool_progress"",""tool_use_id"":""toolu_01"","
         & """tool_name"":""Bash"",""elapsed_time_seconds"":31}" & LF);
      Expect_Lines (Seen, 2, "progress that is no heartbeat counts");
   end A_Heartbeat_Is_No_Output;

   procedure Claude_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Claude,
         Claude_Tool
           ("Bash", "{""command"":""ls -la"",""description"":""List""}"),
         "running ls -la", "Bash runs its command");
      Expect_Action
        (Harnesses.Claude,
         Claude_Tool
           ("Edit",
            "{""file_path"":""/w/a.adb"",""old_string"":""x"","
            & """new_string"":""y""}"),
         "editing /w/a.adb", "Edit edits its file");
      Expect_Action
        (Harnesses.Claude,
         Claude_Tool
           ("Write", "{""file_path"":""/w/b.txt"",""content"":""""}"),
         "editing /w/b.txt", "Write edits its file");
      Expect_Action
        (Harnesses.Claude, Claude_Tool ("Read", "{""file_path"":""/w/c.md""}"),
         "reading /w/c.md", "Read reads its file");
      Expect_Action
        (Harnesses.Claude,
         Claude_Tool ("Grep", "{""pattern"":""Wait""}"), "Grep",
         "any other tool is its name");
      Expect_Action
        (Harnesses.Claude,
         Claude_Tool ("Read", "{""file_path"":""/w/c.md""}") & Claude_Told
         & Claude_Tool ("Bash", "{""command"":""just test""}"),
         "running just test", "the last of them is the action");
   end Claude_Actions;

   procedure No_Tool_Use_Is_No_Action (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Action
        (Harnesses.Claude, Claude_Told, "", "Claude only said something");
   end No_Tool_Use_Is_No_Action;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Activity_Readers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Claude_Calls'Access, "Claude's calls");
      Register_Routine
        (T, Claude_Background_Task'Access, "Claude's background task");
      Register_Routine
        (T, Claude_Subagent'Access, "Claude's subagent");
      Register_Routine
        (T, A_Heartbeat_Is_No_Output'Access, "A heartbeat is no output");
      Register_Routine
        (T, Claude_Actions'Access, "Claude's actions");
      Register_Routine
        (T, No_Tool_Use_Is_No_Action'Access, "No tool use is no action");
   end Register_Tests;

end Synapse.Harness.Claude.Activity_Readers.Tests;
