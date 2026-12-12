with AUnit.Assertions;

package body Synapse.Pipeline.Last_Actions.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := ASCII.LF;

   procedure Expect
     (Harness : Harnesses.Harness_Kind; Text, Expected, Why : String)
   is
      Got : constant String := Of_Transcript (Harness, Text);
   begin
      Assert (Got = Expected, Why & ": [" & Got & "]");
   end Expect;

   --  A line of Claude's `stream-json` output: an assistant message that
   --  calls Tool with Input.
   function Claude_Tool (Tool, Input : String) return String is
     ("{""type"":""assistant"",""message"":{""id"":""msg_01"","
      & """type"":""message"",""role"":""assistant"","
      & """model"":""claude-opus-4"",""content"":[{""type"":""tool_use"","
      & """id"":""toolu_01"",""name"":""" & Tool & """,""input"":" & Input
      & "}],""stop_reason"":null},""parent_tool_use_id"":null,"
      & """session_id"":""5f0e""}" & LF);

   Claude_Said : constant String :=
     "{""type"":""system"",""subtype"":""init"",""session_id"":""5f0e""}" & LF
     & "{""type"":""assistant"",""message"":{""id"":""msg_02"","
     & """content"":[{""type"":""text"",""text"":""Done.""}],"
     & """stop_reason"":""end_turn""},""session_id"":""5f0e""}" & LF;

   procedure Claude_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
   begin
      Expect
        (Claude,
         Claude_Tool
           ("Bash", "{""command"":""ls -la"",""description"":""List""}"),
         "running ls -la", "Bash runs its command");
      Expect
        (Claude,
         Claude_Tool
           ("Edit",
            "{""file_path"":""/w/a.adb"",""old_string"":""x"","
            & """new_string"":""y""}"),
         "editing /w/a.adb", "Edit edits its file");
      Expect
        (Claude,
         Claude_Tool
           ("Write", "{""file_path"":""/w/b.txt"",""content"":""""}"),
         "editing /w/b.txt", "Write edits its file");
      Expect
        (Claude, Claude_Tool ("Read", "{""file_path"":""/w/c.md""}"),
         "reading /w/c.md", "Read reads its file");
      Expect
        (Claude, Claude_Tool ("Grep", "{""pattern"":""Wait""}"), "Grep",
         "any other tool is its name");
      Expect
        (Claude,
         Claude_Tool ("Read", "{""file_path"":""/w/c.md""}") & Claude_Said
         & Claude_Tool ("Bash", "{""command"":""just test""}"),
         "running just test", "the last of them is the action");
   end Claude_Actions;

   function Codex_Item (Event, Item : String) return String is
     ("{""type"":""" & Event & """,""item"":" & Item & "}" & LF);

   procedure Codex_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
   begin
      Expect
        (Codex,
         "{""type"":""thread.started"",""thread_id"":""0199""}" & LF
         & Codex_Item
             ("item.started",
              "{""id"":""item_1"",""type"":""command_execution"","
              & """command"":""/bin/zsh -lc \""sed -n '1,5p' notes.txt\"""","
              & """aggregated_output"":"""",""exit_code"":null,"
              & """status"":""in_progress""}"),
         "running sed -n '1,5p' notes.txt",
         "a command, without the shell it runs in");
      Expect
        (Codex,
         Codex_Item
           ("item.completed",
            "{""id"":""item_2"",""type"":""file_change"",""changes"":"
            & "[{""path"":""/w/result.txt"",""kind"":""add""}],"
            & """status"":""completed""}"),
         "editing /w/result.txt", "a file change edits its first file");
   end Codex_Actions;

   function Opencode_Tool (Tool, Input : String) return String is
     ("{""type"":""tool_use"",""timestamp"":1765500000000,"
      & """sessionID"":""ses_01"",""part"":{""id"":""prt_01"","
      & """sessionID"":""ses_01"",""messageID"":""msg_01"","
      & """type"":""tool"",""callID"":""call_01"",""tool"":""" & Tool
      & """,""state"":{""status"":""completed"",""input"":" & Input
      & ",""output"":""ok""}}}" & LF);

   procedure Opencode_Actions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
   begin
      Expect
        (Opencode, Opencode_Tool ("bash", "{""command"":""git status""}"),
         "running git status", "bash runs its command");
      Expect
        (Opencode, Opencode_Tool ("edit", "{""filePath"":""/w/a.ts""}"),
         "editing /w/a.ts", "edit edits its file");
      Expect
        (Opencode, Opencode_Tool ("write", "{""filePath"":""/w/b.ts""}"),
         "editing /w/b.ts", "write edits its file");
      Expect
        (Opencode, Opencode_Tool ("read", "{""filePath"":""/w/c.ts""}"),
         "reading /w/c.ts", "read reads its file");
      Expect
        (Opencode, Opencode_Tool ("glob", "{""pattern"":""*.ts""}"), "glob",
         "any other tool is its name");
   end Opencode_Actions;

   procedure No_Tool_Use_Is_No_Action (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
   begin
      Expect (Claude, Claude_Said, "", "Claude only said something");
      Expect
        (Codex,
         Codex_Item
           ("item.completed",
            "{""id"":""item_0"",""type"":""agent_message"","
            & """text"":""Looking.""}"),
         "", "Codex only said something");
      Expect
        (Opencode,
         "{""type"":""text"",""sessionID"":""ses_01"",""part"":"
         & "{""type"":""text"",""text"":""Hi""}}" & LF,
         "", "OpenCode only said something");
      Expect (Claude, "", "", "an empty transcript");
   end No_Tool_Use_Is_No_Action;

   procedure An_Action_Is_One_Short_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
      Long : constant String := [1 .. 80 => 'x'];
      Got  : constant String :=
        Of_Transcript
          (Claude,
           Claude_Tool ("Bash", "{""command"":""echo " & Long & """}"));
   begin
      Assert
        (Got'Length = Most
         and then Got (Got'Last - 2 .. Got'Last) = "..."
         and then Got (Got'First .. Got'First + 12) = "running echo ",
         "a long action is cut to" & Integer'Image (Most) & ": " & Got);
      Expect
        (Claude,
         Claude_Tool ("Bash", "{""command"":""cd w &&\nmake""}"),
         "running cd w && make", "a command on two lines reads on one");
      Expect
        (Claude,
         Claude_Tool ("Read", "{""file_path"":""/w/c.md""}")
         & "{""type"":""assistant"",""message"":{""content"":[{""type"":",
         "reading /w/c.md", "a line still being written is ignored");
   end An_Action_Is_One_Short_Line;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Last_Actions");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Claude_Actions'Access, "Claude's actions");
      Register_Routine (T, Codex_Actions'Access, "Codex's actions");
      Register_Routine (T, Opencode_Actions'Access, "OpenCode's actions");
      Register_Routine
        (T, No_Tool_Use_Is_No_Action'Access, "No tool use is no action");
      Register_Routine
        (T, An_Action_Is_One_Short_Line'Access, "An action is one short line");
   end Register_Tests;

end Synapse.Pipeline.Last_Actions.Tests;
