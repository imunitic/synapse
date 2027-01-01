with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Text_Lists;
with Synapse.Test_Replies;
with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Models.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Replies;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Asked_Harnesses is array (Positive range <>) of Asked_Harness;

   LF : constant Character := Character'Val (10);

   procedure Usage_Is_Estimated (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Claude, 400, Ended (J ("{'type':'result','result':'yes yes!'}"))),
         "yes yes!", 102, "a quarter of 400 and 8 bytes");
   end Usage_Is_Estimated;

   procedure Failed_Processes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H of Asked_Harnesses'[Claude, Codex, Opencode] loop
         Check_Failure
           (Reply_Of (H, 0, Ended ("", 2, "no such option" & LF)),
            Image (H) & ": no such option", False, "standard error");
         Check_Failure
           (Reply_Of (H, 0, Ended ("not JSON", 2)),
            Image (H) & ": exit code 2", False, "nothing said");
         Check_Failure
           (Reply_Of (H, 0, Ended ("")),
            Image (H) & ": no answer", False, "no output");
      end loop;
      Check_Failure
        (Reply_Of
           (Claude, 0,
            Ended (J ("{'type':'result','result':'half'}"), 1)),
         "claude: exit code 1", False, "an answer before a crash");
   end Failed_Processes;

   procedure A_Quota_On_Standard_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of (Codex, 0, Ended ("", 1, "Too Many Requests")),
         "codex: Too Many Requests", True, "on standard error");
   end A_Quota_On_Standard_Error;

   procedure A_Code_Fence_Is_Taken_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Answered (Text : String) return Reply is
        (Reply_Of
           (Claude, 0,
            Ended
              (J ("{'type':'result','result':'" & Text
                  & "','usage':{'output_tokens':1}}"))));
   begin
      Check_Answer
        (Answered ("```json\n{}\n```\n"), "{}", 1, "with a language");
      Check_Answer (Answered ("```\n{}\n```"), "{}", 1, "without one");
      Check_Answer
        (Answered ("Use ```x``` here"), "Use ```x``` here", 1,
         "a fence inside");
      Check_Answer (Answered ("```"), "```", 1, "only a fence");
   end A_Code_Fence_Is_Taken_Off;

   --  Notes what it is asked, or cannot start anything.
   type Fake_Runner is limited new Process_Runner.Runner with record
      Ran     : Unbounded_String;
      Opts    : Process_Runner.Options;
      Empty   : Boolean := False;
      Missing : Boolean := False;
   end record;

   overriding
   function Run
     (R       : in out Fake_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result
   is
      Search : Ada.Directories.Search_Type;
      Found  : Ada.Directories.Directory_Entry_Type;
   begin
      if R.Missing then
         raise Process_Runner.Process_Failure with "cannot run " & Program;
      end if;
      R.Ran := To_Unbounded_String (Program);
      R.Opts := Opts;
      R.Empty := True;
      Ada.Directories.Start_Search (Search, To_String (Opts.Cwd), "");
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Found);
         if Ada.Directories.Simple_Name (Found) not in "." | ".." then
            R.Empty := False;
         end if;
      end loop;
      Ada.Directories.End_Search (Search);
      return Ended (J ("{'type':'result','result':'yes'}"));
   end Run;

   procedure Asking (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Fake_Runner;
   begin
      Check_Answer
        (Ask (Runner, Path (Dir), Claude, "Well?"), "yes", 1, "an answer");
      Assert
        (Runner.Ran = "claude"
         and then Runner.Opts.Cwd = Path (Dir) & "/brain/sleep-work"
         and then Runner.Empty,
         "in an empty folder of the brain");
      Assert
        (Runner.Opts.Has_Stdin and then Runner.Opts.Stdin = "Well?",
         "the prompt on standard input");

      Runner.Ran := Null_Unbounded_String;
      Check_Failure
        (Ask (Runner, Path (Dir), Claude, [1 .. Largest_Prompt + 1 => 'x']),
         "the prompt is too long", False, "a long prompt");
      Check_Failure
        (Ask (Runner, "", Claude, "Well?"),
         "there is no folder for the brain", False, "no root");
      Assert (Runner.Ran = "", "neither starts anything");

      Runner.Missing := True;
      Check_Failure
        (Ask (Runner, Path (Dir), Codex, "Well?"),
         "codex: cannot run codex", False, "a harness that is not there");
      Assert
        (Ask (Runner, Path (Dir), Codex, "Well?").Tokens = 0,
         "which uses nothing");
      Remove (Dir);
   end Asking;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Models");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Usage_Is_Estimated'Access,
         "Without a usage the tokens are estimated from the bytes");
      Register_Routine
        (T, Failed_Processes'Access, "A failed process is no answer");
      Register_Routine
        (T, A_Quota_On_Standard_Error'Access,
         "A quota is told by standard error too");
      Register_Routine
        (T, A_Code_Fence_Is_Taken_Off'Access,
         "A code fence round the answer is taken off");
      Register_Routine
        (T, Asking'Access, "Asking runs it in an empty folder, never raises");
   end Register_Tests;

end Synapse.Brain.Agents.Models.Tests;
