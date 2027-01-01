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
with Synapse.Test_Scratch;

package body Synapse.Harness.Codex.Transcripts.Tests is

   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Brain.Agents.Conversations;
   use Synapse.Brain.Agents.Transcripts;
   package Lookups renames Synapse.Brain.Lookups;
   use Synapse.Test_Scratch;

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
        ("../../harness/codex/tests/rollout.jsonl", 100_000));

   function Codex_Item (Item : String) return String is
     ("{""type"":""event_msg"",""payload"":{""type"":""item_completed"","
      & """item"":{" & Item & "}}}" & LF);

   function Codex_Prompt (Text : String) return String is
     (Codex_Item
        ("""type"":""UserMessage"",""content"":[{""type"":""text"","
         & """text"":""" & Text & """}]"));

   function One_Prompt (Text : String) return String is
     (Codex_Prompt (Text));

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
   end The_Sample_Gives_Its_Turns;

   procedure A_Command_Needs_Its_Outcome (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        (Codex_Item
           ("""type"":""CommandExecution"",""command"":[""ls"",""-l""],"
            & """aggregated_output"":"""",""status"":""declined"""),
         "COMMAND ls -l" & LF & "ERROR " & LF);
   end A_Command_Needs_Its_Outcome;

   procedure A_Damaged_Transcript (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text : constant String := Sample;
      Cut  : constant String := Text (Text'First .. Text'Last - 40);
   begin
      Assert
        (Natural (Turns_Of (Cut).Length) in 7 .. 8,
         "loses only the line that is cut off");
      Assert
        (Turn_Vectors."="
           (Turns_Of
              ("no JSON" & LF & LF & "[1]" & LF
               & "{""type"":7,""payload"":[]}" & LF & Text),
            Turns_Of (Text)),
         "skips lines it does not know");
      Assert (Turns_Of ("").Is_Empty, "an empty text");
      Assert (Turns_Of ("{}").Is_Empty, "an empty object");
   end A_Damaged_Transcript;

   procedure The_Session_File_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Item   : constant Reader := (null record);
      Runner : Synapse.Test_Runners.Recording_Runner;
   begin
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "s.jsonl"), "{}");
      declare
         Got : constant Synapse.Core.Optional_Text.Option :=
           Item.Text_Of ("s", Path (Dir, "s.jsonl"), Runner);
      begin
         Assert (Got.Found and then Got.Value = "{}", "the file");
      end;
      Assert (To_String (Runner.Ran) = "", "nothing is run");
      Remove (Dir);
   end The_Session_File_Is_Read;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Transcripts");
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
        (T, A_Damaged_Transcript'Access,
         "unknown and cut-off lines are skipped");
      Register_Routine
        (T, The_Session_File_Is_Read'Access,
         "the file of the session is read");
   end Register_Tests;

end Synapse.Harness.Codex.Transcripts.Tests;
