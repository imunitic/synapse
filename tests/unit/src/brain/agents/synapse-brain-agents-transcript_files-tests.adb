with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Core.Text_Lists;
with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Transcript_Files.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   package Process_Runner renames Synapse.Ports.Process_Runner;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  Notes the command line and gives Answer, or cannot start anything.
   type Fake_Runner is limited new Process_Runner.Runner with record
      Ran     : Unbounded_String;
      Answer  : Process_Runner.Result;
      Missing : Boolean := False;
   end record;

   overriding
   function Run
     (R       : in out Fake_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result
   is
      pragma Unreferenced (Opts);
   begin
      if R.Missing then
         raise Process_Runner.Process_Failure with "cannot run " & Program;
      end if;
      R.Ran := To_Unbounded_String (Program);
      for Arg of Args loop
         Append (R.Ran, " " & Arg);
      end loop;
      return R.Answer;
   end Run;

   function Started
     (Harness : Harness_Kind; Session, Transcript : String := "")
      return Entries.Item
   is
     (Kind       => Entries.Session_Started,
      Origin     => Origin_Of (Harness),
      Session    => To_Unbounded_String (Session),
      Transcript => To_Unbounded_String (Transcript),
      others     => <>);

   procedure A_File_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Fake_Runner;
      Got    : Maybe_Text;
   begin
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "s.jsonl"), "{}");
      for H in Claude .. Codex loop
         Got := Text_Of (Started (H, "s", Path (Dir, "s.jsonl")), Runner);
         Assert (Got.Found and then Got.Value = "{}", Image (H));
         Assert
           (not Text_Of (Started (H, "s", Path (Dir, "gone.jsonl")), Runner)
                  .Found,
            "a file that is gone");
         Assert (not Text_Of (Started (H, "s"), Runner).Found, "no path");
      end loop;
      Assert
        (not Text_Of (Started (Unknown, "s", Path (Dir, "s.jsonl")), Runner)
               .Found,
         "no known harness");
      Assert (Runner.Ran = "", "nothing is run");
      Remove (Dir);
   end A_File_Is_Read;

   procedure Opencode_Is_Asked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Runner : Fake_Runner;
      Got    : Maybe_Text;
   begin
      Runner.Answer.Output := To_Unbounded_String ("{""messages"":[]}");
      Got := Text_Of (Started (Opencode, "ses_1"), Runner);
      Assert
        (Got.Found and then Got.Value = "{""messages"":[]}", "its output");
      Assert
        (Runner.Ran = "opencode session export --standalone -- ses_1",
         To_String (Runner.Ran));
      Runner.Answer.Exit_Code := 1;
      Assert
        (not Text_Of (Started (Opencode, "ses_2"), Runner).Found,
         "a session that is gone");
      Runner.Missing := True;
      Assert
        (not Text_Of (Started (Opencode, "ses_1"), Runner).Found,
         "no opencode");
      Runner.Ran := Null_Unbounded_String;
      Runner.Answer.Exit_Code := 0;
      Runner.Missing := False;
      Assert
        (not Text_Of (Started (Opencode), Runner).Found
         and then Runner.Ran = "",
         "a session without an id");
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
         "Claude Code and Codex: the file of the session");
      Register_Routine
        (T, Opencode_Is_Asked'Access, "OpenCode: what its export prints");
   end Register_Tests;

end Synapse.Brain.Agents.Transcript_Files.Tests;
