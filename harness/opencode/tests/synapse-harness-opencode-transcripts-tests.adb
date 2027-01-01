with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Lookups;
with Synapse.Core.Optional_Text;
with Synapse.Core.UTF8;
with Synapse.Test_Runners;

package body Synapse.Harness.Opencode.Transcripts.Tests is

   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Brain.Agents.Conversations;
   use Synapse.Brain.Agents.Transcripts;
   package Lookups renames Synapse.Brain.Lookups;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The turns, each as its kind and text on a line.
   function Listed (Turns : Turn_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for T of Turns loop
         Append (Result, T.Kind'Image & " " & To_String (T.Text) & LF);
      end loop;
      return To_String (Result);
   end Listed;

   function Turns_Of (Text : String) return Turn_Vectors.Vector is
      Item : constant Reader := (null record);
   begin
      return Item.Turns (Text);
   end Turns_Of;

   procedure Check (Text, Expected : String) is
      Got : constant String := Listed (Turns_Of (Text));
   begin
      Assert (Got = Expected, "got: " & Got);
   end Check;

   function Sample return String is
     (Synapse.Adapters.File_Bytes.Read
        ("../../harness/opencode/tests/export.json", 100_000));

   function Opencode_Session (Messages : String) return String is
     ("{""info"":{},""messages"":[" & Messages & "]}");

   function Opencode_Prompt (Text : String) return String is
     ("{""type"":""user"",""text"":""" & Text & """}");

   function Opencode_Tool (Name, State : String) return String is
     ("{""type"":""assistant"",""content"":[{""type"":""tool"",""name"":"""
      & Name & """,""state"":{""input"":{""command"":""run it""}," & State
      & "}}]}");

   function One_Prompt (Text : String) return String is
     (Opencode_Session (Opencode_Prompt (Text)));

   --  What every transcript goes through, as this reader hands it on.
   procedure The_Shared_Rules_Hold (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Kept : constant String := "PERSON my words" & LF;
      --  Two bytes each, after one byte: the cut falls inside a character.
      Wide : constant String :=
        "x" & Longest_Turn * (Character'Val (16#C3#) & Character'Val (16#A9#));
   begin
      Check
        (One_Prompt ("use password=made-up here"),
         "PERSON use password=[secret] here" & LF);
      --  Also one that the cut would have taken apart.
      declare
         Long : constant String :=
           To_String
             (Turns_Of
                (One_Prompt
                   ((Longest_Turn - 12) * "x" & " token=made-up-word")) (1)
                .Text);
      begin
         Assert (Index (Long, "made") = 0, "got: " & Long);
      end;
      Check
        (One_Prompt
           ("<system-reminder>\nnot mine\n</system-reminder>my words"),
         Kept);
      Check (One_Prompt ("my words\n\n[SYNAPSE-STOP-NUDGE]\nnot mine"), Kept);
      Check
        (One_Prompt ("my words\n" & Lookups.Heading & "\n- not mine"), Kept);
      Check
        (One_Prompt ("the block [SYNAPSE-X] in a line"),
         "PERSON the block [SYNAPSE-X] in a line" & LF);
      Check (One_Prompt ("<system-reminder>not mine"), "");
      declare
         Got : constant String :=
           To_String (Turns_Of (One_Prompt (Wide)) (1).Text);
      begin
         Assert (Got'Length = Longest_Turn - 1, Got'Length'Image);
         Assert (Synapse.Core.UTF8.Is_Valid (Got), "whole characters");
      end;
      Assert
        (Length (Turns_Of (One_Prompt (Longest_Turn * "x")) (1).Text) =
           Longest_Turn,
         "one that just fits");
   end The_Shared_Rules_Hold;

   procedure The_Sample_Gives_Its_Turns (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Expected : constant String :=
        "PERSON Run the tests of the parser." & LF
        & "COMMAND make test-parser" & LF
        & "ERROR make: *** No rule to make target 'test-parser'.  Stop." & LF
        & "AGENT There is no such target. I will run all tests." & LF
        & "PERSON No, use `just test-one parser` instead." & LF
        & "COMMAND just test-one parser" & LF
        & "RESULT 12 tests passed" & LF
        & "AGENT The tests of the parser pass." & LF;
   begin
      Check (Sample, Expected);
      Assert
        (Turns_Of (Sample) (2).At_Time = "2026-01-31T09:30:02.000Z",
         "the time of a command");
   end The_Sample_Gives_Its_Turns;

   procedure A_Command_Needs_Its_Outcome (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        (Opencode_Session (Opencode_Tool ("shell", """status"":""running""")),
         "");
      Check
        (Opencode_Session
           (Opencode_Tool
              ("shell",
               """status"":""error"",""error"":{""message"":""no shell""}")),
         "COMMAND run it" & LF & "ERROR no shell" & LF);
   end A_Command_Needs_Its_Outcome;

   procedure Other_Tools_And_Stops (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Stop : constant String :=
        Synapse.Brain.Agents.Stop_Heading & "\n- a fragment";
   begin
      Check
        (Opencode_Session
           (Opencode_Tool ("read", """status"":""completed""") & ","
            & Opencode_Tool
                ("shell",
                 """status"":""error"",""error"":{""message"":""" & Stop
                 & """}")),
         "");
   end Other_Tools_And_Stops;

   procedure A_Damaged_Transcript (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Turns_Of ("{""messages"":[{""type"":""user""").Is_Empty,
         "an export that is cut off");
      Assert (Turns_Of ("").Is_Empty, "an empty text");
      Assert (Turns_Of ("{}").Is_Empty, "an empty object");
   end A_Damaged_Transcript;

   procedure Opencode_Is_Asked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item   : constant Reader := (null record);
      Runner : Synapse.Test_Runners.Recording_Runner;

      function Asked (Session : String)
        return Synapse.Core.Optional_Text.Option
      is (Item.Text_Of (Session, "", Runner));
   begin
      Runner.Answer.Output := To_Unbounded_String ("{""messages"":[]}");
      declare
         Got : constant Synapse.Core.Optional_Text.Option := Asked ("ses_1");
      begin
         Assert
           (Got.Found and then Got.Value = "{""messages"":[]}", "its output");
      end;
      Assert
        (To_String (Runner.Ran) =
           "opencode session export --standalone -- ses_1",
         To_String (Runner.Ran));
      Runner.Answer.Exit_Code := 1;
      Assert (not Asked ("ses_2").Found, "a session that is gone");
      Runner.Ran := Null_Unbounded_String;
      Runner.Answer.Exit_Code := 0;
      Assert
        (not Asked ("").Found and then To_String (Runner.Ran) = "",
         "a session without an id");
   end Opencode_Is_Asked;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Transcripts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Sample_Gives_Its_Turns'Access,
         "the sample gives its turns");
      Register_Routine
        (T, The_Shared_Rules_Hold'Access,
         "secrets, added text and long texts");
      Register_Routine
        (T, A_Command_Needs_Its_Outcome'Access,
         "a command comes with its outcome");
      Register_Routine
        (T, Other_Tools_And_Stops'Access,
         "other tools and stopped commands give no turn");
      Register_Routine
        (T, A_Damaged_Transcript'Access,
         "a cut-off export gives no turns");
      Register_Routine
        (T, Opencode_Is_Asked'Access,
         "what its export prints");
   end Register_Tests;

end Synapse.Harness.Opencode.Transcripts.Tests;
