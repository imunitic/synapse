with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Ports.Hook_Dialect;

package body Synapse.Harness.Codex.Dialects.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   use type Synapse.Ports.Hook_Dialect.Hook_Event;

   subtype Hook_Event is Synapse.Ports.Hook_Dialect.Hook_Event;

   function Read (Payload : String) return Hook_Event is
      Item : constant Dialect := (null record);
   begin
      return Item.Read (Payload);
   end Read;

   procedure Same (Got : Unbounded_String; Wanted, What : String) is
   begin
      Assert (To_String (Got) = Wanted, What & ": " & To_String (Got));
   end Same;

   procedure A_Payload_Gives_Each_Field (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got : Hook_Event;
   begin
      Got := Read
        ("{""session_id"": ""s1"", ""cwd"": ""/repo"", ""prompt"""
         & ": ""hi"", ""source"
         & """: ""clear"", ""transcript_path"": ""/t.jsonl"", ""hoo"
         & "k_event_name"""
         & ": ""PostToolUse"", ""agent_id"": ""a1"", ""tool_input"""
         & ": {""command"":"
         & " ""*** Update File: a.ext""}, ""tool_response"": ""out""}");
      Same (Got.Session, "s1", "session");
      Same (Got.Directory, "/repo", "directory");
      Same (Got.Prompt, "hi", "prompt");
      Same (Got.Command, "*** Update File: a.ext", "command");
      Same (Got.Result_Text, "out", "result text");
      Same (Got.Edited_File, "/repo/a.ext", "edited file");
      Same (Got.Start_Source, "clear", "start source");
      Same (Got.Transcript_Path, "/t.jsonl", "transcript path");
      Same (Got.Event_Name, "PostToolUse", "event name");
      Assert (Got.Failed = False, "failed");
      Assert (Got.Subagent = True, "subagent");
   end A_Payload_Gives_Each_Field;

   procedure A_Damaged_Payload_Has_No_Fields (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Damaged : constant array (Positive range <>) of Unbounded_String :=
        [To_Unbounded_String (""),
         To_Unbounded_String ("not json"),
         To_Unbounded_String ("[1, 2]"),
         To_Unbounded_String ("{""session_id"": ")];
   begin
      for Text of Damaged loop
         declare
            Got : constant Hook_Event := Read (To_String (Text));
         begin
            Assert
              (Got = (others => <>), "no field of " & To_String (Text));
         end;
      end loop;
   end A_Damaged_Payload_Has_No_Fields;

   procedure Context_And_Refusal_Go_Out_As_JSON
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Item : Dialect := (null record);
   begin
      Assert
        (Item.Context ("{}", "Stop", "a ""b""") =
         "{""hookSpecificOutput"":{""hookEventName"":""Stop"","
         & """additionalContext"":""a \""b\""""}}" & LF,
         "context: " & Item.Context ("{}", "Stop", "a ""b"""));
      Assert
        (Item.Refusal ("{}", "no" & LF & "way") =
         "{""hookSpecificOutput"":{""hookEventName"":""PreToolUse"","
         & """permissionDecision"":""deny"","
         & """permissionDecisionReason"":""no\nway""}}" & LF,
         "refusal: " & Item.Refusal ("{}", "no" & LF & "way"));
   end Context_And_Refusal_Go_Out_As_JSON;

   procedure An_Apply_Patch_Names_Its_File_Relative_To_The_Cwd
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      --  Line as it stands in JSON.
      function Patched (Line : String) return Unbounded_String is
        (Read
           ("{""cwd"": ""/repo"", ""tool_input"": {""command"": "
            & """*** Begin Patch\n" & Line & "\n*** End Patch""}}")
           .Edited_File);
   begin
      Same (Patched ("*** Update File: lib/calc.ext"), "/repo/lib/calc.ext",
            "update");
      Same (Patched ("*** Add File: brand/new.txt"), "/repo/brand/new.txt",
            "add");
      Same
        (Patched ("*** Update File: /elsewhere/calc.ext\r"),
         "/elsewhere/calc.ext", "absolute stays");
      Same (Patched ("*** Delete File: gone.ext"), "", "a delete names none");
   end An_Apply_Patch_Names_Its_File_Relative_To_The_Cwd;

   procedure Nothing_Says_That_A_Command_Failed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : Hook_Event;
   begin
      Got := Read
        ("{""tool_response"": ""ls: x: No such file\n"", "
         & """error"": ""ignored""}");
      Same (Got.Result_Text, "ls: x: No such file" & LF, "text");
      Assert (not Got.Failed, "not failed");
   end Nothing_Says_That_A_Command_Failed;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Dialects");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Payload_Gives_Each_Field'Access,
         "A payload gives each field");
      Register_Routine
        (T, A_Damaged_Payload_Has_No_Fields'Access,
         "A damaged payload has no fields");
      Register_Routine
        (T, Context_And_Refusal_Go_Out_As_JSON'Access,
         "Context and a refusal go out as JSON");
      Register_Routine
        (T, An_Apply_Patch_Names_Its_File_Relative_To_The_Cwd'Access,
         "An apply_patch names its file relative to the cwd");
      Register_Routine
        (T, Nothing_Says_That_A_Command_Failed'Access,
         "Nothing says that a command failed");
   end Register_Tests;

end Synapse.Harness.Codex.Dialects.Tests;
