with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Pipeline.Activities.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := ASCII.LF;

   --  The open call of T is Text, or there is none when Text is empty.
   procedure Expect_Open (T : Tracker; Text, Why : String) is
      Got : constant Synapse.Core.Optional_Text.Option := Open_Call (T);
   begin
      Assert
        (Got.Found = (Text /= "")
         and then (not Got.Found or else To_String (Got.Value) = Text),
         Why & ": ["
         & (if Got.Found then To_String (Got.Value) else "none") & "]");
   end Expect_Open;

   procedure Expect_Lines (T : Tracker; Count : Natural; Why : String) is
   begin
      Assert (Lines (T) = Count, Why & ":" & Natural'Image (Lines (T)));
   end Expect_Lines;

   --  Lines of Claude's `stream-json` output. Parent is the JSON of
   --  `parent_tool_use_id`: the call of the subagent a line belongs to.

   function Claude_Uses
     (Id, Tool, Input : String; Parent : String := "null") return String
   is ("{""type"":""assistant"",""message"":{""model"":""claude-opus-5-5"","
       & """id"":""msg_01"",""type"":""message"",""role"":""assistant"","
       & """content"":[{""type"":""tool_use"",""id"":""" & Id
       & """,""name"":""" & Tool & """,""input"":" & Input
       & ",""caller"":{""type"":""direct""}}],""stop_reason"":null},"
       & """parent_tool_use_id"":" & Parent & ",""session_id"":""5f0e""}"
       & LF);

   function Claude_Runs
     (Id, Command : String; Parent : String := "null") return String
   is (Claude_Uses (Id, "Bash", "{""command"":""" & Command & """}", Parent));

   function Claude_Result
     (Id, Content : String; Parent : String := "null") return String
   is ("{""type"":""user"",""message"":{""role"":""user"",""content"":"
       & "[{""tool_use_id"":""" & Id & """,""type"":""tool_result"","
       & """content"":""" & Content & """,""is_error"":false}]},"
       & """parent_tool_use_id"":" & Parent & ",""session_id"":""5f0e""}"
       & LF);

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

   Claude_Said : constant String :=
     "{""type"":""assistant"",""message"":{""id"":""msg_02"","
     & """content"":[{""type"":""text"",""text"":""Done.""}],"
     & """stop_reason"":""end_turn""},""session_id"":""5f0e""}" & LF;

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
      Seen   : Tracker (Harnesses.Claude);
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

   function Codex_Item (Event, Id, Rest : String) return String
   is ("{""type"":""" & Event & """,""item"":{""id"":""" & Id & """," & Rest
       & "}}" & LF);

   function Codex_Command (Event, Id, Command : String) return String
   is (Codex_Item
         (Event, Id,
          """type"":""command_execution"",""command"":""/bin/zsh -lc '"
          & Command & "'"",""aggregated_output"":"""",""exit_code"":null,"
          & """status"":""in_progress"""));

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
        (Shows_Calls (Harnesses.Claude)
         and then Shows_Calls (Harnesses.Codex)
         and then not Shows_Calls (Harnesses.Opencode),
         "only OpenCode does not print a call when it begins");
   end Opencode_Shows_No_Calls;

   procedure A_Cut_Line_Is_Read_Once_Whole (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Call  : constant String := Claude_Runs ("toolu_01", "just test");
      Whole : constant String := Call & Claude_Result ("toolu_01", "ok");
      Seen  : Tracker (Harnesses.Claude);
      Bytes : Tracker (Harnesses.Claude);
   begin
      Seen.Take (Call (Call'First .. Call'First + 99));
      Expect_Lines (Seen, 0, "half a line is no line");
      Expect_Open (Seen, "", "half a line opens nothing");
      Seen.Take ("");
      Seen.Take (Call (Call'First + 100 .. Call'Last - 1));
      Expect_Lines (Seen, 0, "a line ends with its line break");
      Seen.Take (LF & "" & LF & "not JSON" & LF);
      Expect_Open (Seen, "running just test", "the line has come whole");
      Expect_Lines (Seen, 2, "a blank line does not count, other text does");

      for C of Whole loop
         Bytes.Take ("" & C);
      end loop;
      Expect_Lines (Bytes, 2, "one character at a time");
      Expect_Open (Bytes, "", "the result has closed the call");
   end A_Cut_Line_Is_Read_Once_Whole;

   procedure Calls_Are_Numbered (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Codex);

      procedure Take (Event, Id : String) is
      begin
         Seen.Take
           ("{""type"":""item." & Event & """,""item"":{""id"":""" & Id
            & """,""type"":""command_execution"",""command"":""ls""}}"
            & ASCII.LF);
      end Take;

      procedure Expect (Calls, Open : Natural; What : String) is
      begin
         Assert
           (Seen.Calls = Calls and then Seen.Open_Number = Open,
            What & ":" & Seen.Calls'Image & " calls, open is"
            & Seen.Open_Number'Image);
      end Expect;
   begin
      Expect (0, 0, "at the start");
      Take ("started", "a");
      Take ("started", "b");
      Expect (2, 1, "two open, the first is the oldest");
      Take ("completed", "a");
      Expect (2, 2, "the second is the oldest now");
      Take ("completed", "b");
      Expect (2, 0, "none is open");
      Take ("started", "a");
      Expect (3, 3, "a new call has a new number");
   end Calls_Are_Numbered;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Activities");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Claude_Calls'Access, "Claude's calls");
      Register_Routine
        (T, Claude_Background_Task'Access, "Claude's background task");
      Register_Routine (T, Claude_Subagent'Access, "Claude's subagent");
      Register_Routine
        (T, A_Heartbeat_Is_No_Output'Access, "A heartbeat is no output");
      Register_Routine (T, Codex_Calls'Access, "Codex's calls");
      Register_Routine
        (T, Opencode_Shows_No_Calls'Access, "OpenCode shows no calls");
      Register_Routine
        (T, A_Cut_Line_Is_Read_Once_Whole'Access,
         "A cut line is read once whole");
      Register_Routine
        (T, Calls_Are_Numbered'Access,
         "Calls are numbered in the order they begin");
   end Register_Tests;

end Synapse.Pipeline.Activities.Tests;
