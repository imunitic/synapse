with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents.Conversations;
with Synapse.Core.Harnesses;

package body Synapse.Brain.Agents.Transcripts.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Harness_Kind;
   use Conversations;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   subtype Known_Harness is Harness_Kind (Found => True);

   Known : constant array (1 .. 3) of Known_Harness :=
     [Claude, Codex, Opencode];
   Every : constant array (1 .. 4) of Harness_Kind :=
     [Unknown, Claude, Codex, Opencode];

   function Sample (H : Known_Harness) return String is
     (Synapse.Adapters.File_Bytes.Read
        ("../../harness/" & Image (H) & "/tests/"
         & (case H.Value is
               when Synapse.Core.Harnesses.Claude   => "transcript.jsonl",
               when Synapse.Core.Harnesses.Codex    => "rollout.jsonl",
               when Synapse.Core.Harnesses.Opencode => "export.json"),
         100_000));

   --  The turns, each as its kind and text on a line.
   function Listed (Turns : Turn_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for T of Turns loop
         Append (Result, T.Kind'Image & " " & To_String (T.Text) & LF);
      end loop;
      return To_String (Result);
   end Listed;

   procedure Check (H : Known_Harness; Text, Expected : String) is
      Got : constant String := Listed (Read (H, Text));
   begin
      Assert (Got = Expected, Image (H) & " got: " & Got);
   end Check;

   procedure All_Three_Give_The_Same_Turns (T : in out Test_Cases_Class) is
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
      for H of Known loop
         Check (H, Sample (H), Expected);
         Assert
           (Turn_Vectors."=" (Read (H, Sample (H)),
                              Read (Claude, Sample (Claude))),
            Image (H) & " has the times of the others");
      end loop;
      Assert (Read (Unknown, Sample (Claude)).Is_Empty, "no known harness");
   end All_Three_Give_The_Same_Turns;

   procedure What_A_Turn_Goes_Through (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Turns : Turn_Vectors.Vector;
   begin
      Add (Turns, Person, "  token=made-up-word " & LF, "then");
      Add (Turns, Person, "  " & LF, "then");
      Add (Turns, Conversations.Result, "", "then");
      Add_Command (Turns, " ", "output", False, "then");
      Add_Command (Turns, "git push", Stop_Heading, True, "then");
      Add_Command (Turns, "ls", "a" & LF & "[SYNAPSE-X] b", False, "then");
      Assert
        (Listed (Turns) =
           "PERSON token=[secret]" & LF & "RESULT " & LF & "COMMAND ls" & LF
           & "RESULT a" & LF,
         "got: " & Listed (Turns));
   end What_A_Turn_Goes_Through;

   procedure A_Harness_Is_Its_Image_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H of Every loop
         Assert (Harness_Of (Image (H)) = H, Image (H));
      end loop;
      Assert (Image (Claude) = "claude", "lower case");
      Assert (Harness_Of ("vim") = Unknown, "another program");
      Assert (Harness_Of ("") = Unknown, "no program");
      for H of Every loop
         Assert (Harness_Of (Origin_Of (H)) = H, "as an origin");
      end loop;
      Assert (Length (Origin_Of (Unknown)) = 0, "none is no origin");
   end A_Harness_Is_Its_Image_And_Back;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Transcripts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Harness_Is_Its_Image_And_Back'Access,
         "A harness is its image and back");
      Register_Routine
        (T, All_Three_Give_The_Same_Turns'Access,
         "all three harnesses give the same turns");
      Register_Routine
        (T, What_A_Turn_Goes_Through'Access,
         "a turn is cleaned, and an empty or stopped one left out");
   end Register_Tests;

end Synapse.Brain.Agents.Transcripts.Tests;
