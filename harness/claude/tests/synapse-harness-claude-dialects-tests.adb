with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Ports.Hook_Dialect;

package body Synapse.Harness.Claude.Dialects.Tests is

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
         & " ""ls"", ""file_path"": ""/a.ext""}, ""tool_response"":"
         & " {""stdout"": """
         & "out"", ""stderr"": """"}}");
      Same (Got.Session, "s1", "session");
      Same (Got.Directory, "/repo", "directory");
      Same (Got.Prompt, "hi", "prompt");
      Same (Got.Command, "ls", "command");
      Same (Got.Result_Text, "out", "result text");
      Same (Got.Edited_File, "/a.ext", "edited file");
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

   procedure A_Failed_Command_Is_In_The_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got : Hook_Event;
   begin
      Got := Read
        ("{""tool_input"": {""command"": ""ls x""}, "
         & """error"": ""Exit code 1""}");
      Same (Got.Command, "ls x", "command");
      Same (Got.Result_Text, "Exit code 1", "text");
      Assert (Got.Failed, "failed");
   end A_Failed_Command_Is_In_The_Error;

   procedure Output_And_Error_Come_On_Lines_Of_Their_Own
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      --  Output and Errors as they stand in JSON.
      function Streams (Output, Errors : String) return Unbounded_String is
        (Read
           ("{""tool_response"": {""stdout"": """ & Output
            & """, ""stderr"": """ & Errors & """}}").Result_Text);
   begin
      Same (Streams ("a", "b"), "a" & LF & "b", "a line feed between");
      Same (Streams ("a\n", "b"), "a" & LF & "b", "only one");
      Same (Streams ("", "b"), "b", "only an error");
      Same (Streams ("", ""), "", "neither");
   end Output_And_Error_Come_On_Lines_Of_Their_Own;

   procedure The_Edited_File_Is_The_Input_S_Else_The_Response_S
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Same
        (Read ("{""tool_response"": {""filePath"": ""/a/c.ext""}}")
           .Edited_File,
         "/a/c.ext", "filePath");
      Same
        (Read
           ("{""tool_input"": {""file_path"": ""/first.ext""}, "
            & """tool_response"": {""filePath"": ""/second.ext""}}")
           .Edited_File,
         "/first.ext", "file_path wins");
   end The_Edited_File_Is_The_Input_S_Else_The_Response_S;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Dialects");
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
        (T, A_Failed_Command_Is_In_The_Error'Access,
         "A failed command is in the error");
      Register_Routine
        (T, Output_And_Error_Come_On_Lines_Of_Their_Own'Access,
         "Output and error come on lines of their own");
      Register_Routine
        (T, The_Edited_File_Is_The_Input_S_Else_The_Response_S'Access,
         "The edited file is the input's, else the response's");
   end Register_Tests;

end Synapse.Harness.Claude.Dialects.Tests;
