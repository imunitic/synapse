with Ada.Directories;

with GNAT.OS_Lib;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Record_File;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Hooks.Brain_Support.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Environment;
   use Synapse.Test_Repo;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   package Entries renames Synapse.Brain.Entries;
   package Store renames Synapse.Brain.Store;

   use type Entries.Entry_Kind;
   use type Store.State;
   use type Synapse.Brain.Harness_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   LF : constant Character := Character'Val (10);

   Now : constant String := "2026-12-23T10:00:00+01:00";

   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   --  A home, a vault and a work directory in Dir.
   procedure Set_Up (F : in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Root_Rel));
      F.Clock.Now := +Now;
   end Set_Up;

   --  The payload Text as a hook reads it.
   function Payload_Of
     (F : aliased in out Fixture; Text : String) return Common.Payload is
   begin
      F.Console.Set_Stdin (Text);
      return Common.Read (Env (F));
   end Payload_Of;

   function Sample
     (F : aliased in out Fixture; Name : String) return Common.Payload is
     (Payload_Of
        (F,
         Synapse.Adapters.File_Bytes.Read
           ("fixtures/brain/hooks/" & Name & ".json", 100_000)));

   procedure A_Session_Has_Its_Harness_Id_And_Project
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      Git
        (Repo (Dir), "remote", "add", "origin",
         "https://example.com/o/widget.git");
      declare
         In_Repo : constant Maybe_Session :=
           Session_Of
             (Env (F),
              Payload_Of
                (F,
                 "{""session_id"": ""s1"", ""cwd"": "
                 & Common.Json_String (Repo (Dir)) & "}"),
              Synapse.Brain.Opencode);
         Outside : constant Maybe_Session :=
           Session_Of
             (Env (F), Sample (F, "codex-PostToolUse"), Synapse.Brain.Codex);
      begin
         Assert (In_Repo.Found, "a session");
         Assert (In_Repo.Value.Harness = Synapse.Brain.Opencode, "harness");
         Assert (In_Repo.Value.Id = "s1", "its id");
         Assert
           (In_Repo.Value.Project = "widget",
            "the project: " & To_String (In_Repo.Value.Project));
         Assert (In_Repo.Value.Root = Path (Dir, Root_Rel), "the root");
         Assert (Outside.Found, "a sample payload");
         Assert
           (Outside.Value.Id = "00000000-0000-4000-8000-000000000001",
            "the id of the sample");
         Assert
           (Outside.Value.Project = Synapse.Brain.General,
            "general outside a repository");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Session_Has_Its_Harness_Id_And_Project;

   procedure Some_Sessions_Get_No_Brain (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Has_Brain
        (Name : String; Harness : Synapse.Brain.Harness_Kind) return Boolean
      is (Session_Of (Env (F), Sample (F, Name), Harness).Found);
   begin
      Set_Up (F, Dir);
      Assert
        (Has_Brain ("claude-PostToolUse", Synapse.Brain.Claude),
         "a session of its own");
      Assert
        (not Has_Brain ("claude-PostToolUse", Synapse.Brain.Unknown),
         "an unknown harness");
      Assert
        (not Has_Brain ("claude-PostToolUse-subagent", Synapse.Brain.Claude),
         "a subagent of Claude Code");
      Assert
        (not Has_Brain ("codex-PostToolUse-subagent", Synapse.Brain.Codex),
         "a subagent of Codex");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert
        (not Has_Brain ("claude-PostToolUse", Synapse.Brain.Claude),
         "switched off");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Some_Sessions_Get_No_Brain;

   procedure Without_A_Work_Directory_There_Is_No_Brain
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Assert
        (not Session_Of
               (Env (F), Sample (F, "claude-PostToolUse"),
                Synapse.Brain.Claude).Found,
         "neither a work directory nor a home");
   end Without_A_Work_Directory_There_Is_No_Brain;

   procedure Entries_Carry_The_Session (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Items : Entries.Entry_Vectors.Vector;
      Read  : Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      Set_Up (F, Dir);
      declare
         S : constant Session :=
           (Root    => +Path (Dir, Root_Rel),
            Harness => Synapse.Brain.Codex,
            Id      => +"s1",
            Project => +"syn",
            others  => <>);
      begin
         Assert (Open (S).State = Store.No_Brain, "nothing known yet");
         Items.Append
           (Entries.Item'
              (Kind => Entries.Used, Target => +"f-1", others => <>));
         Items.Append
           (Entries.Item'
              (Kind => Entries.Stopped, Target => +"f-2", others => <>));
         Assert (Add (Env (F), S, Items), "written");
         Assert (Open (S).State = Store.Ready, "now there is a brain");
      end;
      Synapse.Brain.Record_File.Read_From
        (Store.Record_Path (Path (Dir, Root_Rel)), 0, Read, Next);
      Assert (Natural (Read.Length) = 2, "both entries");
      Assert
        (Read (1).Kind = Entries.Used and then Read (1).Target = "f-1"
         and then Read (2).Kind = Entries.Stopped
         and then Read (2).Target = "f-2",
         "what they say");
      for E of Read loop
         Assert (E.At_Time = Now, "the time");
         Assert (E.Harness = Synapse.Brain.Codex, "the harness");
         Assert (E.Session = "s1", "the session");
         Assert (E.Project = "syn", "the project");
      end loop;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Entries_Carry_The_Session;

   procedure A_Folder_That_Cannot_Be_Written_Is_No_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Items : Entries.Entry_Vectors.Vector;
      S     : Session;
   begin
      Set_Up (F, Dir);
      --  A file where the root should be.
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "file"), "x");
      S.Root := +Path (Dir, "file");
      Items.Append
        (Entries.Item'
           (Kind => Entries.Used, Target => +"f-1", others => <>));
      Assert (not Add (Env (F), S, Items), "not written");
      Assert (Open (S).State /= Store.Ready, "no brain");
      Nap_If_Due (Env (F), S, Open (S));
      Assert
        (F.Console.Out_Text = "" and then F.Console.Err_Text = "",
         "nothing is said");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Folder_That_Cannot_Be_Written_Is_No_Error;

   procedure A_Nap_Starts_Only_When_It_Is_Due (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      Ran   : constant String  := Path (Dir, "ran.txt");
      F     : aliased Fixture;
      Items : Entries.Entry_Vectors.Vector;
      S     : Session;
      Hook  : Environment := Env (F);
   begin
      Set_Up (F, Dir);
      S.Root := +Path (Dir, Root_Rel);

      --  A fake `synapse` beside the hook that writes down its arguments.
      Ada.Directories.Create_Path (Path (Dir, "bin"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "bin/synapse"),
         "#!/bin/sh" & LF & "echo ""$*"" >> '" & Ran & "'" & LF);
      GNAT.OS_Lib.Set_Executable (Path (Dir, "bin/synapse"));
      Hook.Argv0 := +Path (Dir, "bin/synapse-hook");

      Items.Append
        (Entries.Item'
           (Kind => Entries.Used, Target => +"f-1", others => <>));
      Assert (Add (Hook, S, Items), "a short record");
      Nap_If_Due (Hook, S, Open (S));
      delay 0.5;
      Assert (not Ada.Directories.Exists (Ran), "no nap for a short record");

      Items.Clear;
      Items.Append
        (Entries.Item'
           (Kind   => Entries.Used,
            Target => (Store.Most_Waiting + 1) * 'x',
            others => <>));
      Assert (Add (Hook, S, Items), "a long record");
      Nap_If_Due (Hook, S, Open (S));
      if not On_Windows then
         for Attempt in 1 .. 50 loop
            exit when
              Ada.Directories.Exists (Ran)
              and then
                Synapse.Adapters.File_Bytes.Read (Ran, 1_000)'Length > 0;
            delay 0.1;
         end loop;
         Assert (Ada.Directories.Exists (Ran), "the nap was started");
         Assert
           (Synapse.Adapters.File_Bytes.Read (Ran, 1_000) = "brain nap" & LF,
            "its arguments");
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Nap_Starts_Only_When_It_Is_Due;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Brain_Support");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Session_Has_Its_Harness_Id_And_Project'Access,
         "A session has its harness, id and project");
      Register_Routine
        (T, Some_Sessions_Get_No_Brain'Access,
         "Some sessions get no brain");
      Register_Routine
        (T, Without_A_Work_Directory_There_Is_No_Brain'Access,
         "Without a work directory there is no brain");
      Register_Routine
        (T, Entries_Carry_The_Session'Access, "Entries carry the session");
      Register_Routine
        (T, A_Folder_That_Cannot_Be_Written_Is_No_Error'Access,
         "A folder that cannot be written is no error");
      Register_Routine
        (T, A_Nap_Starts_Only_When_It_Is_Due'Access,
         "A nap starts only when it is due");
   end Register_Tests;

end Synapse.Hooks.Brain_Support.Tests;
