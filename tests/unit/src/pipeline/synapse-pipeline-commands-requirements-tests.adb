with GNAT.OS_Lib;

with AUnit.Assertions;

package body Synapse.Pipeline.Commands.Requirements.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Skills : constant String :=
     "prompts may rely on skills that have to be installed here; they cannot "
     & "be found reliably, so read the prompts" & LF;

   overriding
   function Run
     (R       : in out Memory_Runner;
      Program : String;
      Args    : Synapse.Core.Text_Lists.Vector;
      Opts    : Synapse.Ports.Process_Runner.Options)
      return Synapse.Ports.Process_Runner.Result
   is
      pragma Unreferenced (Opts);
      Call : Unbounded_String := To_Unbounded_String (Program);
   begin
      for Arg of Args loop
         Append (Call, " " & Arg);
      end loop;
      R.Calls.Append (Call);
      if R.Fails then
         raise Synapse.Ports.Process_Runner.Process_Failure;
      end if;
      return (Exit_Code => R.Exit_Code, Output => R.Output, Errors => <>);
   end Run;

   --  The warnings for an export with these harnesses and models, one a
   --  line.
   function Warned
     (F         : aliased in out Fixture;
      R         : aliased in out Memory_Runner;
      Harnesses : Lists.Vector := Lists.Vectors.Empty_Vector;
      Models    : Lists.Vector := Lists.Vectors.Empty_Vector) return String
   is
      Item   : Exports.Export;
      Result : Unbounded_String;
   begin
      Item.Harnesses := Harnesses;
      Item.Models := Models;
      for Warning of Warnings (Env_With (F, R), Item) loop
         Append (Result, Warning & LF);
      end loop;
      return To_String (Result);
   end Warned;

   --  PATH is /usr/bin and /tools; OpenCode is in the second.
   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set
        ("PATH", "/usr/bin" & GNAT.OS_Lib.Path_Separator & "/tools");
      F.Files.Add_File ("/tools/opencode", "");
   end Set_Up;

   procedure Expect (Got, Wanted, What : String) is
   begin
      Assert (Got = Wanted, What & ": " & Got);
   end Expect;

   procedure A_Harness_On_Path_Is_Not_A_Warning (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      Expect
        (Warned (F, R, Harnesses => Args ("opencode")), Skills,
         "in any directory of PATH");
      Assert (R.Calls.Is_Empty, "and it is not run");
   end A_Harness_On_Path_Is_Not_A_Warning;

   procedure A_Harness_That_Is_Not_On_Path_Is_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : aliased Fixture;
      Nowhere : aliased Fixture;
      R       : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File ("/elsewhere/codex", "");
      Expect
        (Warned (F, R, Harnesses => Args ("codex", "opencode")),
         "codex is not installed here, and the pipeline uses it" & LF
         & Skills,
         "only the missing one");
      Expect
        (Warned (Nowhere, R, Harnesses => Args ("claude")),
         "claude is not installed here, and the pipeline uses it" & LF
         & Skills,
         "without PATH");
      Expect
        (Warned (F, R, Harnesses => Args ("new" & LF & "one")),
         """new\none"" is not a harness known here, and the pipeline uses it"
         & LF & Skills,
         "an unknown one, on one line");
   end A_Harness_That_Is_Not_On_Path_Is_A_Warning;

   procedure Pathext_Is_Tried (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File ("/tools/claude.CMD", "");
      Expect
        (Warned (F, R, Harnesses => Args ("claude")),
         "claude is not installed here, and the pipeline uses it" & LF
         & Skills,
         "not when it is not set");
      F.Base.Vars.Set ("PATHEXT", ".COM;.EXE;.CMD");
      Expect
        (Warned (F, R, Harnesses => Args ("claude")), Skills,
         "each extension");
   end Pathext_Is_Tried;

   procedure An_Opencode_Model_It_Does_Not_List_Is_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      R.Output := To_Unbounded_String ("a/one" & LF & "a/two-large" & LF);
      Expect
        (Warned (F, R, Models => Args ("a/one", "a/two", "b/three")),
         "opencode does not list the model ""a/two"" here, and the pipeline "
         & "uses it" & LF
         & "opencode does not list the model ""b/three"" here, and the "
         & "pipeline uses it" & LF & Skills,
         "each one that is not a whole line");
      Assert
        (Natural (R.Calls.Length) = 1
         and then To_String (R.Calls (1)) = "opencode models",
         "it is asked once");
   end An_Opencode_Model_It_Does_Not_List_Is_A_Warning;

   procedure A_Listed_Opencode_Model_Is_Not (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      R.Output :=
        To_Unbounded_String
          ("a/one" & Character'Val (13) & LF & "b/c/two");
      Expect
        (Warned (F, R, Models => Args ("a/one", "b/c/two")), Skills,
         "with either line end, or none");
   end A_Listed_Opencode_Model_Is_Not;

   procedure An_Opencode_Model_May_Not_Be_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : aliased Fixture;
      Nowhere : aliased Fixture;
      Failing : aliased Memory_Runner;
      Broken  : aliased Memory_Runner;
      Unused  : aliased Memory_Runner;

      Wanted : constant String :=
        "these models could not be checked here: ""a/one""" & LF & Skills;
   begin
      Set_Up (F);
      Failing.Exit_Code := 1;
      Broken.Fails := True;
      Expect
        (Warned (F, Failing, Models => Args ("a/one")), Wanted,
         "OpenCode fails");
      Expect
        (Warned (F, Broken, Models => Args ("a/one")), Wanted,
         "it cannot be started");
      Expect
        (Warned (Nowhere, Unused, Models => Args ("a/one")), Wanted,
         "it is not installed");
      Assert (Unused.Calls.Is_Empty, "and then it is not run");
   end An_Opencode_Model_May_Not_Be_Checked;

   procedure A_Claude_Model_Is_Named_As_Not_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      Expect
        (Warned (F, R, Models => Args ("opus", "gpt-5", "opus")),
         "these models could not be checked here: ""gpt-5"", ""opus""" & LF
         & Skills,
         "all on one line, each once");
      Assert (R.Calls.Is_Empty, "nothing is run for them");
   end A_Claude_Model_Is_Named_As_Not_Checked;

   procedure The_Note_On_Skills_Is_Always_There (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Expect (Warned (F, R), Skills, "with nothing else to say");
   end The_Note_On_Skills_Is_Always_There;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Requirements");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Harness_On_Path_Is_Not_A_Warning'Access,
         "A harness on PATH is not a warning");
      Register_Routine
        (T, A_Harness_That_Is_Not_On_Path_Is_A_Warning'Access,
         "A harness that is not on PATH is a warning");
      Register_Routine (T, Pathext_Is_Tried'Access, "PATHEXT is tried");
      Register_Routine
        (T, An_Opencode_Model_It_Does_Not_List_Is_A_Warning'Access,
         "An OpenCode model it does not list is a warning");
      Register_Routine
        (T, A_Listed_Opencode_Model_Is_Not'Access,
         "A listed OpenCode model is not");
      Register_Routine
        (T, An_Opencode_Model_May_Not_Be_Checked'Access,
         "An OpenCode model is named as not checked when it cannot be");
      Register_Routine
        (T, A_Claude_Model_Is_Named_As_Not_Checked'Access,
         "A Claude model is named as not checked");
      Register_Routine
        (T, The_Note_On_Skills_Is_Always_There'Access,
         "The note on skills is always there");
   end Register_Tests;

end Synapse.Pipeline.Commands.Requirements.Tests;
