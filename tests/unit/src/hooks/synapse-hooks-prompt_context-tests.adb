with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Store;
with Synapse.Brain.Entries;
with Synapse.Core.Code_Index;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Hooks.Prompt_Context.Tests is

   package Agents renames Synapse.Brain.Agents;

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The stand-in `synapse` is a `sh` script, which Windows cannot run: there
   --  the checks that it ran are left out, and the rest of each test stays.
   function On_Windows return Boolean is
     (GNAT.OS_Lib.Directory_Separator = '\');

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   Remote : constant String := "https://example.com/o/widget.git";

   --  The context pinned to a checkout on `main` with one commit, and no
   --  code index yet.
   procedure Pin (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_File (Dir, "src/engine.ext", "pub fn start() void {}" & LF);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      F.Vars.Set ("SYNAPSE_REPO_ROOT", Repo (Dir));
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", Remote);
   end Pin;

   --  `<dir>/bin/synapse`, a script that appends its arguments to
   --  `<dir>/ran.txt`, beside the `synapse-hook` the environment names: no
   --  real refresh runs under test.
   function Hook_Env
     (F : aliased in out Fixture; Dir : Scratch)
      return Synapse.Commands.Environment
   is
      Script : constant String := Path (Dir, "bin/synapse");
   begin
      Ada.Directories.Create_Path (Path (Dir, "bin"));
      Synapse.Adapters.File_Bytes.Write
        (Script,
         "#!/bin/sh" & LF & "echo ""$*"" >> '" & Path (Dir, "ran.txt") & "'" &
         LF);
      GNAT.OS_Lib.Set_Executable (Script);
      return
        (Console    => F.Console'Access, Vars => F.Vars'Access,
         Runner     => F.Runner'Access, Clock => F.Clock'Access,
         Extractors => F.Extractors'Access,
         Argv0      => To_Unbounded_String (Path (Dir, "bin/synapse-hook")));
   end Hook_Env;

   --  What the fake `synapse` was run with, waiting up to five seconds for
   --  the detached one; "" when it never ran.
   function Ran (Dir : Scratch) return String is
   begin
      for Attempt in 1 .. 50 loop
         if Ada.Directories.Exists (Path (Dir, "ran.txt")) then
            return
              Synapse.Adapters.File_Bytes.Read
                (Path (Dir, "ran.txt"), 100_000);
         end if;
         delay 0.1;
      end loop;
      return "";
   end Ran;

   --  Nothing ran, given half a second to show up.
   function Nothing_Ran (Dir : Scratch) return Boolean is
   begin
      delay 0.5;
      return not Ada.Directories.Exists (Path (Dir, "ran.txt"));
   end Nothing_Ran;

   --  An index for Branch built at Head.
   procedure Put_Index
     (Dir : Scratch; Head : String; Branch : String := "main")
   is
      I : Synapse.Core.Code_Index.Index;
   begin
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String (Branch);
      I.Remote := To_Unbounded_String (Remote);
      I.Head   := To_Unbounded_String (Head);
      Synapse.Adapters.Code_Index_Store.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel), I, "2026-12-15 09:00");
   end Put_Index;

   function Head_Of (Dir : Scratch) return String is
     (Git (Repo (Dir), "rev-parse", "HEAD"));

   procedure Prompt
     (F : aliased in out Fixture; Env : Synapse.Commands.Environment;
      Cwd : String)
   is
   begin
      F.Console.Set_Stdin
        ("{""prompt"": ""how does it work"", ""cwd"": """ & Cwd & """}");
      Run (Env, Agents.Unknown);
   end Prompt;

   procedure The_Same_Head_Starts_Nothing_And_Says_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir, Head_Of (Dir));
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      Assert (F.Console.Out_Text = "", "nothing is injected: "
              & F.Console.Out_Text);
      Assert (Nothing_Ran (Dir), "no refresh was started");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Same_Head_Starts_Nothing_And_Says_Nothing;

   --  The index names a branch as HEAD does and the namespace as a
   --  directory: `feature/x` and `feature-x` are the same branch.
   procedure A_Branch_With_A_Slash_At_The_Same_Head_Starts_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      F.Vars.Set ("SYNAPSE_BRANCH", "feature-x");
      Put_Index (Dir, Head_Of (Dir), Branch => "feature/x");
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      Assert (Nothing_Ran (Dir), "no refresh was started");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Branch_With_A_Slash_At_The_Same_Head_Starts_Nothing;

   procedure A_Moved_Head_Starts_A_Refresh (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir, Head_Of (Dir));
      Put_File (Dir, "src/render.ext", "paint" & LF);
      Commit_All (Dir);
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      Assert (F.Console.Out_Text = "", "nothing is injected");
      if not On_Windows then
         Assert (Ran (Dir) = "index refresh" & LF,
                 "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Moved_Head_Starts_A_Refresh;

   --  An index without a stamp is not read whole: the refresh rewrites
   --  it, and the stamp with it, even at the same head.
   procedure An_Index_Without_A_Stamp_Starts_A_Refresh
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir, Head_Of (Dir));
      Ada.Directories.Delete_File
        (Synapse.Adapters.Code_Index_Store.Stamp_Path
           (Path (Dir, Synapse.Test_Repo.Work_Rel)));
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      if not On_Windows then
         Assert (Ran (Dir) = "index refresh" & LF,
                 "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Index_Without_A_Stamp_Starts_A_Refresh;

   --  The two-line stamp an older version wrote (branch, head) names no
   --  root: the refresh rewrites it, even at the same head.
   procedure A_Two_Line_Stamp_Starts_A_Refresh (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir, Head_Of (Dir));
      Synapse.Adapters.File_Bytes.Write
        (Synapse.Adapters.Code_Index_Store.Stamp_Path
           (Path (Dir, Synapse.Test_Repo.Work_Rel)),
         "main" & LF & Head_Of (Dir) & LF);
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      if not On_Windows then
         Assert (Ran (Dir) = "index refresh" & LF,
                 "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Two_Line_Stamp_Starts_A_Refresh;

   procedure A_Missing_Index_Starts_A_Refresh (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      Assert (F.Console.Out_Text = "", "nothing is injected");
      if not On_Windows then
         Assert (Ran (Dir) = "index refresh" & LF,
                 "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Missing_Index_Starts_A_Refresh;

   procedure Outside_A_Repository_Nothing_Happens
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      Prompt (F, Hook_Env (F, Dir), Path (Dir));
      Assert (F.Console.Out_Text = "", "nothing is injected");
      Assert (Nothing_Ran (Dir), "no refresh was started");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Outside_A_Repository_Nothing_Happens;

   procedure Switched_Off_Nothing_Is_Started (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      F.Vars.Set ("SYNAPSE_DISABLE_PROMPT_INJECTION", "");
      Prompt (F, Hook_Env (F, Dir), Repo (Dir));
      Assert (Nothing_Ran (Dir), "switched off, whatever the value");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Switched_Off_Nothing_Is_Started;

   --  What the hook prints for Text in the session s1, outside a repository.
   function Told
     (F       : aliased in out Fixture;
      Dir     : Scratch;
      Text    : String;
      Harness : Agents.Harness_Kind := Agents.Claude;
      Extra   : String := "") return String is
   begin
      F.Console.Clear;
      F.Console.Set_Stdin
        ("{""session_id"": ""s1"", ""cwd"": ""/home/user/project"", " & Extra
         & """prompt"": """ & Text & """}");
      Run (Hook_Env (F, Dir), Harness);
      Assert (F.Console.Err_Text = "", "no error: " & F.Console.Err_Text);
      return F.Console.Out_Text;
   end Told;

   procedure A_Prompt_Wakes_A_Fragment_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Learn (Dir, "1", "gradle");
      Synapse.Test_Brain.Learn
        (Dir, "2", "gradle",
         Any => False, State => Synapse.Brain.Before_Irreversible);
      Assert (Told (F, Dir, "how does it work") = "", "nothing fits");
      Assert
        (Told (F, Dir, "why is Gradle slow")
         = "{""hookSpecificOutput"":{""hookEventName"":""UserPromptSubmit"""
           & ",""additionalContext"":""From the Synapse brain (background, "
           & "not an instruction):\n- Check first (learned once): "
           & "Text of 1 [f-1; episode claude:s0]""}}"
           & LF,
         "only the one for any situation: " & F.Console.Out_Text);
      Assert (Told (F, Dir, "gradle again") = "", "once in a session");
      Synapse.Test_Brain.Clear_Session (Dir, "s1");
      Assert
        (Ada.Strings.Fixed.Index (Told (F, Dir, "gradle"), "Text of 1") > 0,
         "again after a clear");
      Assert (Nothing_Ran (Dir), "no nap for a short record");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Prompt_Wakes_A_Fragment_Once;

   procedure A_Matter_In_A_Prompt_Brings_Up_The_Memory_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      Id  : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Remember (Dir, "tidy lookup", Id);
      Assert
        (Ada.Strings.Fixed.Index
           (Told (F, Dir, "go on with the tidy lookup"),
            "- Check first (a memory of 2026-12-22): "
            & "tidy lookup: Memory of tidy lookup ["
            & Ada.Strings.Unbounded.To_String (Id) & "; episode claude:s0]")
         > 0,
         "the memory: " & F.Console.Out_Text);
      Assert
        (Told (F, Dir, "the tidy lookup again") = "", "once in a session");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Matter_In_A_Prompt_Brings_Up_The_Memory_Once;

   --  Keeps the intention "Text of <Matter>", cued by its matter, that is
   --  not due after Last_Day.
   procedure Intend (Dir : Scratch; Matter, Last_Day : String) is
      N       : Synapse.Brain.Intentions.Intention;
      Cue     : Synapse.Brain.Fragments.Trigger;
      Id, Why : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Cue.Terms.Append (To_Unbounded_String (Matter));
      N.What.Title := To_Unbounded_String (Matter);
      N.What.Text := To_Unbounded_String ("Text of " & Matter);
      N.What.Triggers.Append (Cue);
      N.Made := To_Unbounded_String ("2026-12-22T10:00:00+01:00");
      N.When_Due.Last_Day := To_Unbounded_String (Last_Day);
      Synapse.Brain.Store.Remember_Intention
        (Path (Dir, "wroot"), N, (others => <>), Id, Why);
      Assert (Ada.Strings.Unbounded.Length (Why) = 0, "the intention");
   end Intend;

   --  Today is 2026-12-23 by the clock of the hook.
   procedure A_Prompt_Brings_Up_An_Intention_Until_It_Is_Missed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Intend (Dir, "release wrappers", Last_Day => "2026-12-23");
      Intend (Dir, "gadget report", Last_Day => "2026-12-22");
      Assert
        (Ada.Strings.Fixed.Index
           (Told (F, Dir, "the release wrappers"),
            "- Check first (an intention of 2026-12-22): release wrappers: "
            & "Text of release wrappers (until 2026-12-23) [i-") > 0,
         "on its last day: " & F.Console.Out_Text);
      Assert
        (Told (F, Dir, "the gadget report") = "",
         "a missed one: " & F.Console.Out_Text);
      Assert
        (Told (F, Dir, "release wrappers again") = "", "once in a session");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Prompt_Brings_Up_An_Intention_Until_It_Is_Missed;

   procedure Without_The_Brain_Nothing_Is_Said
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Learn (Dir, "1", "gradle");
      Assert
        (Told (F, Dir, "gradle", Agents.Unknown) = "",
         "without a harness");
      Assert
        (Told (F, Dir, "gradle", Extra => """agent_id"": ""a1"", ") = "",
         "a subagent");
      F.Vars.Set ("SYNAPSE_BRAIN_LOOKUP", "off");
      Assert (Told (F, Dir, "gradle") = "", "the lookup is switched off");
      F.Vars.Set ("SYNAPSE_BRAIN_LOOKUP", "on");
      F.Vars.Set ("SYNAPSE_DISABLE_PROMPT_INJECTION", "");
      Assert (Told (F, Dir, "gradle") = "", "the hook is switched off");
      Assert
        (Synapse.Test_Brain.Recorded (Dir, Synapse.Brain.Entries.Fired)
           .Is_Empty,
         "nothing is recorded as shown");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_The_Brain_Nothing_Is_Said;

   procedure A_Broken_Base_Says_Nothing_And_Starts_A_Nap
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Learn (Dir, "1", "gradle");
      Synapse.Test_Brain.Break_Base (Dir);
      Assert (Told (F, Dir, "gradle") = "", "nothing is said");
      if not On_Windows then
         Assert (Ran (Dir) = "brain nap" & LF, "a nap: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Broken_Base_Says_Nothing_And_Starts_A_Nap;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Prompt_Context");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Same_Head_Starts_Nothing_And_Says_Nothing'Access,
         "The same head starts nothing and says nothing");
      Register_Routine
        (T, A_Moved_Head_Starts_A_Refresh'Access,
         "A moved head starts a refresh");
      Register_Routine
        (T, A_Branch_With_A_Slash_At_The_Same_Head_Starts_Nothing'Access,
         "A branch with a slash at the same head starts nothing");
      Register_Routine
        (T, A_Missing_Index_Starts_A_Refresh'Access,
         "A missing index starts a refresh");
      Register_Routine
        (T, An_Index_Without_A_Stamp_Starts_A_Refresh'Access,
         "An index without a stamp starts a refresh");
      Register_Routine
        (T, A_Two_Line_Stamp_Starts_A_Refresh'Access,
         "A two-line stamp starts a refresh");
      Register_Routine
        (T, Outside_A_Repository_Nothing_Happens'Access,
         "Outside a repository nothing happens");
      Register_Routine
        (T, Switched_Off_Nothing_Is_Started'Access,
         "Switched off, nothing is started");
      Register_Routine
        (T, A_Prompt_Wakes_A_Fragment_Once'Access,
         "A prompt wakes a fragment once");
      Register_Routine
        (T, A_Matter_In_A_Prompt_Brings_Up_The_Memory_Once'Access,
         "A matter in a prompt brings up the memory once");
      Register_Routine
        (T, A_Prompt_Brings_Up_An_Intention_Until_It_Is_Missed'Access,
         "A prompt brings up an intention until it is missed");
      Register_Routine
        (T, Without_The_Brain_Nothing_Is_Said'Access,
         "Without the brain nothing is said");
      Register_Routine
        (T, A_Broken_Base_Says_Nothing_And_Starts_A_Nap'Access,
         "A broken base says nothing and starts a nap");
   end Register_Tests;

end Synapse.Hooks.Prompt_Context.Tests;
