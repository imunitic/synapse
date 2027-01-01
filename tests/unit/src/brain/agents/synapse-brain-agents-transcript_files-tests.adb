with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Test_Runners;
with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Transcript_Files.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Started
     (Harness : Harness_Kind; Session, Transcript : String := "")
      return Entries.Item
   is
     (Kind       => Entries.Episode_Began,
      Origin     => Origin_Of (Harness),
      Episode    => To_Unbounded_String (Session),
      Trace      => To_Unbounded_String (Transcript),
      others     => <>);

   procedure A_File_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Synapse.Test_Runners.Recording_Runner;
      Got    : Maybe_Text;
   begin
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "s.jsonl"), "{}");
      Got := Text_Of (Started (Claude, "s", Path (Dir, "s.jsonl")), Runner);
      Assert (Got.Found and then Got.Value = "{}", "the file");
      Assert
        (not Text_Of (Started (Codex, "s", Path (Dir, "gone.jsonl")), Runner)
               .Found,
         "a file that is gone");
      Assert (not Text_Of (Started (Claude, "s"), Runner).Found, "no path");
      Assert
        (not Text_Of (Started (Unknown, "s", Path (Dir, "s.jsonl")), Runner)
               .Found,
         "no known harness");
      Assert (To_String (Runner.Ran) = "", "nothing is run");
      Remove (Dir);
   end A_File_Is_Read;

   procedure Opencode_Is_Asked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Runner : Synapse.Test_Runners.Recording_Runner;
      Got    : Maybe_Text;
   begin
      Runner.Answer.Output := To_Unbounded_String ("{""messages"":[]}");
      Got := Text_Of (Started (Opencode, "ses_1"), Runner);
      Assert
        (Got.Found and then Got.Value = "{""messages"":[]}", "its output");
      Assert
        (Runner.Ran = "opencode session export --standalone -- ses_1",
         To_String (Runner.Ran));
      Runner.Missing := True;
      Assert
        (not Text_Of (Started (Opencode, "ses_1"), Runner).Found,
         "no opencode, and nothing is raised");
   end Opencode_Is_Asked;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Transcript_Files");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_File_Is_Read'Access,
         "the file of the session, by its origin");
      Register_Routine
        (T, Opencode_Is_Asked'Access, "OpenCode: what its export prints");
   end Register_Tests;

end Synapse.Brain.Agents.Transcript_Files.Tests;
