with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Harnesses;
with Synapse.Harness.Claude.Activity_Readers;
with Synapse.Harness.Claude.Dialects;
with Synapse.Harness.Codex.Activity_Readers;
with Synapse.Harness.Codex.Dialects;
with Synapse.Harness.Opencode.Activity_Readers;
with Synapse.Harness.Opencode.Dialects;
with Synapse.Harness.Opencode.Model_Lists;
with Synapse.Harness.Pipeline_Registry;
with Synapse.Ports.Hook_Dialect;

package body Synapse.Harness.Registry.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   package Harnesses renames Synapse.Core.Harnesses;
   package Kinds renames Synapse.Core.Harnesses.Kind_Options;

   function Read
     (Payload : String) return Synapse.Ports.Hook_Dialect.Hook_Event
   is (Dialect_For (Kinds.None).Read (Payload));

   procedure Without_A_Harness_Every_Shape_Is_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (Read ("{""tool_response"": ""text""}").Result_Text = "text",
              "one text");
      Assert
        (Read ("{""tool_response"": {""stdout"": ""out""}}").Result_Text =
         "out",
         "the streams");
      Assert (Read ("{""error"": ""bad""}").Failed, "the error");
      Assert
        (Read ("{""tool_input"": {""file_path"": ""/a.ext""}}").Edited_File =
         "/a.ext",
         "file_path");
      Assert
        (Read ("{""tool_response"": {""filePath"": ""/b.ext""}}")
           .Edited_File = "/b.ext",
         "filePath");
      Assert
        (Read
           ("{""cwd"": ""/repo"", ""tool_input"": {""command"": "
            & """*** Begin Patch\n*** Update File: lib/calc.ext\n""}}")
           .Edited_File = "/repo/lib/calc.ext",
         "a Codex apply_patch");
   end Without_A_Harness_Every_Shape_Is_Read;

   procedure A_Field_That_Is_Not_A_Text_Is_None
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : Synapse.Ports.Hook_Dialect.Hook_Event;
   begin
      Got := Read
        ("{""prompt"": ""hi"", ""cwd"": """", ""session_id"": 1, "
         & """tool_input"": {""command"": 2}, ""source"": null}");
      Assert (Got.Prompt = "hi", "a text");
      Assert (Got.Directory = "", "an empty one");
      Assert (Got.Session = "", "a number");
      Assert (Got.Command = "", "a nested number");
      Assert (Got.Start_Source = "", "a null");
   end A_Field_That_Is_Not_A_Text_Is_None;

   procedure Each_Harness_Has_Its_Dialect (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Dialect_For (Kinds.Of_Value (Harnesses.Claude)) in
           Claude.Dialects.Dialect'Class,
         "Claude");
      Assert
        (Dialect_For (Kinds.Of_Value (Harnesses.Codex)) in
           Codex.Dialects.Dialect'Class,
         "Codex");
      Assert
        (Dialect_For (Kinds.Of_Value (Harnesses.Opencode)) in
           Opencode.Dialects.Dialect'Class,
         "OpenCode");
   end Each_Harness_Has_Its_Dialect;

   procedure Each_Harness_Has_Its_Activity_Reader
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Pipeline_Registry.Activity_Reader_For (Harnesses.Claude).all in
           Claude.Activity_Readers.Reader'Class,
         "Claude");
      Assert
        (Pipeline_Registry.Activity_Reader_For (Harnesses.Codex).all in
           Codex.Activity_Readers.Reader'Class,
         "Codex");
      Assert
        (Pipeline_Registry.Activity_Reader_For (Harnesses.Opencode).all in
           Opencode.Activity_Readers.Reader'Class,
         "OpenCode");
   end Each_Harness_Has_Its_Activity_Reader;

   procedure Only_Opencode_Lists_Its_Models (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Pipeline_Registry.Model_Lister_For (Harnesses.Claude) = null
         and then Pipeline_Registry.Model_Lister_For (Harnesses.Codex) = null,
         "Claude and Codex");
      Assert
        (Pipeline_Registry.Model_Lister_For (Harnesses.Opencode).all in
           Opencode.Model_Lists.Lister'Class,
         "OpenCode");
   end Only_Opencode_Lists_Its_Models;

   procedure Without_A_Harness_The_Answer_Has_The_Same_Shape
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Item        : Synapse.Ports.Hook_Dialect.Dialect'Class :=
        Dialect_For (Kinds.None);
      Claude_Item : Claude.Dialects.Dialect;
   begin
      Assert
        (Item.Context ("{}", "Stop", "x") =
         Claude_Item.Context ("{}", "Stop", "x"),
         "context");
      Assert
        (Item.Refusal ("{}", "x") = Claude_Item.Refusal ("{}", "x"),
         "refusal");
   end Without_A_Harness_The_Answer_Has_The_Same_Shape;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Registry");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Without_A_Harness_Every_Shape_Is_Read'Access,
         "Without a harness every shape is read");
      Register_Routine
        (T, A_Field_That_Is_Not_A_Text_Is_None'Access,
         "A field that is not a text is none");
      Register_Routine
        (T, Each_Harness_Has_Its_Dialect'Access,
         "Each harness has its dialect");
      Register_Routine
        (T, Each_Harness_Has_Its_Activity_Reader'Access,
         "Each harness has its activity reader");
      Register_Routine
        (T, Only_Opencode_Lists_Its_Models'Access,
         "Only OpenCode lists its models");
      Register_Routine
        (T, Without_A_Harness_The_Answer_Has_The_Same_Shape'Access,
         "Without a harness the answer has the same shape");
   end Register_Tests;

end Synapse.Harness.Registry.Tests;
