with Ada.Containers;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Intentions;
with Synapse.Brain.Store;
with Synapse.Core.Code_Index;
with Synapse.Core.Command_Map;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Common;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Hooks.Session_Start.Tests is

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

   Engine_Source : constant String :=
     "pub fn start() void {}" & LF & "pub fn stop() void {}" & LF &
     "const x = 1;" & LF;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  The context pinned to a checkout on `main`, with no code index yet.
   procedure Pin (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_File (Dir, "src/engine.ext", Engine_Source);
      Put_File (Dir, "src/render.ext", "paint" & LF);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      F.Vars.Set ("SYNAPSE_REPO_ROOT", Repo (Dir));
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", Remote);
   end Pin;

   --  `<dir>/bin/synapse`, a script that appends its arguments and working
   --  directory to `<dir>/ran.txt`, beside the `synapse-hook` the
   --  environment names: no real refresh runs under test.
   --  Written once: a second write while a detached run of the first still
   --  executes it fails on Linux with "Text file busy".
   procedure Put_Fake_Synapse (Dir : Scratch) is
      Script : constant String := Path (Dir, "bin/synapse");
   begin
      if Ada.Directories.Exists (Script) then
         return;
      end if;
      Ada.Directories.Create_Path (Path (Dir, "bin"));
      Synapse.Adapters.File_Bytes.Write
        (Script,
         "#!/bin/sh" & LF & "echo ""$* in $PWD"" >> '" &
         Path (Dir, "ran.txt") & "'" & LF);
      GNAT.OS_Lib.Set_Executable (Script);
   end Put_Fake_Synapse;

   function Hook_Env
     (F : aliased in out Fixture; Dir : Scratch)
      return Synapse.Commands.Environment
   is
   begin
      Put_Fake_Synapse (Dir);
      return
        (Console    => F.Console'Access, Vars => F.Vars'Access,
         Runner     => F.Runner'Access, Clock => F.Clock'Access,
         Extractors => F.Extractors'Access,
         Argv0      => To_Unbounded_String (Path (Dir, "bin/synapse-hook")));
   end Hook_Env;

   --  What the fake `synapse` was run with, waiting up to five seconds for a
   --  detached one; "" when it never ran.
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

   function Sample return Synapse.Core.Code_Index.Index is
      I : Synapse.Core.Code_Index.Index;
      C : Synapse.Core.Code_Index.Cluster;
      A : Synapse.Core.Code_Index.Area;
   begin
      C.Key    := To_Unbounded_String ("src");
      C.Folder := To_Unbounded_String ("src");
      C.Name   := To_Unbounded_String ("The engine");
      C.Area   := To_Unbounded_String ("src");
      C.Files.Append (To_Unbounded_String ("src/engine.ext"));
      C.Files.Append (To_Unbounded_String ("src/render.ext"));
      A.Key        := To_Unbounded_String ("src");
      A.Folder     := To_Unbounded_String ("src");
      A.Name       := To_Unbounded_String ("The engine");
      A.File_Count := 2;
      A.Clusters.Append (To_Unbounded_String ("src"));
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (C);
      I.Areas.Append (A);
      return I;
   end Sample;

   procedure Put_Index (Dir : Scratch) is
   begin
      Synapse.Adapters.Code_Index_Store.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel), Sample, "2026-12-15 09:00");
   end Put_Index;

   Building : constant String :=
     "The code index for this checkout is being built; synapse index map " &
     "shows it when it is done.";

   procedure With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir);
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "vault/Index.md"), "# vault index" & LF);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert
           (Has
              (Text,
               "Synapse Vault index (" & Path (Dir, "vault/Index.md") & ")"),
            "the vault index: " & Text);
         Assert
           (Has
              (Text,
               Synapse.Core.Code_Index.Render_Area_Map (Sample) & LF &
               Synapse.Core.Command_Map.Render),
            "the area map, then the command map: " & Text);
         Assert
           (Has (Text, "Code index for widget@main (1 areas, 1 clusters):")
            and then Has (Text, "- The engine -- src/ | 1 cluster, 2 files")
            and then Has (Text, "`synapse index show <area>` lists its"),
            "the area heading, its line and the closing line: " & Text);
         Assert (not Has (Text, Building), "nothing is being built");
         Assert (not Has (Text, "Synapse namespace"), "and no graph pointer");
      end;
      if not On_Windows then
         Assert
           (Has (Ran (Dir), "index refresh in "),
            "a refresh was run and waited for: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected;

   procedure Without_An_Index_One_Is_Started_And_Said_To_Be_Built
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert (Has (Text, Building), "the building line: " & Text);
         Assert
           (Has (Text, Synapse.Core.Command_Map.Render),
            "and the command map");
         Assert (not Has (Text, "Code index for"), "but no area map");
      end;
      if not On_Windows then
         Assert
           (Has (Ran (Dir), "index refresh"),
            "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_An_Index_One_Is_Started_And_Said_To_Be_Built;

   procedure Without_A_Vault_The_Code_Part_Is_Still_There
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "nowhere"));
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert (Has (Text, "isn't configured"), "the warning: " & Text);
         Assert
           (Has (Text, Synapse.Core.Code_Index.Render_Area_Map (Sample)),
            "and the area map");
         Assert
           (Has (Text, Synapse.Core.Command_Map.Render),
            "and the command map");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Vault_The_Code_Part_Is_Still_There;

   procedure Outside_A_Repository_There_Is_No_Code_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "vault/Index.md"), "# vault index" & LF);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Path (Dir)).Value);
      begin
         Assert (Has (Text, "# vault index"), "the vault index: " & Text);
         Assert (not Has (Text, Building), "nothing is built");
         Assert (not Has (Text, "Synapse commands by question:"),
                 "and no command map");
      end;
      delay 0.5;
      Assert
        (not Ada.Directories.Exists (Path (Dir, "ran.txt")),
         "no refresh was started");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Outside_A_Repository_There_Is_No_Code_Part;

   procedure Without_A_Vault_It_Says_How_To_Configure_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "nowhere"));
      declare
         Text : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Repo (Dir));
      begin
         Assert (Text.Found, "says it");
         Assert
           (Has
              (To_String (Text.Value),
               "Synapse Vault isn't configured, or its directory isn't reachable"),
            "named: " & To_String (Text.Value));
         Assert
           (not Has (To_String (Text.Value), "Synapse namespace"),
            "and nothing of the graph");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Vault_It_Says_How_To_Configure_One;

   procedure A_Vault_With_No_Index_Offers_To_Seed_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      declare
         Where : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Repo (Dir));
      begin
         Assert
           (Has
              (To_String (Where.Value),
               "No Index.md found at " & Path (Dir, "vault/Index.md") &
               " -- the configured Synapse Vault has no index yet. Offer to seed it from the shipped default ("),
            "offered: " & To_String (Where.Value));
      end;
      F.Vars.Set ("CLAUDE_PLUGIN_ROOT", Path (Dir, "plugin"));
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "(" & Path (Dir, "plugin") & "/Index.md.template)"),
         "from the plugin root");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Vault_With_No_Index_Offers_To_Seed_One;

   procedure The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Ada.Directories.Create_Path (Path (Dir, "content"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-claude.md"), "FROM OLD NAME" & LF);
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM OLD NAME"),
         "the name from before the rename, when the new one is missing");
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-instructions.md"), "FROM CONTENT" & LF);
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM CONTENT")
         and then not Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM OLD NAME"),
         "the content root, the new name before the old");
      Ada.Directories.Create_Path (Path (Dir, "plugin"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "plugin/synapse-instructions.md"), "FROM PLUGIN" & LF);
      F.Vars.Set ("CLAUDE_PLUGIN_ROOT", Path (Dir, "plugin"));
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM PLUGIN"),
         "the plugin root first");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them;

   procedure Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", "");
      F.Vars.Set ("HOME", Path (Dir, "empty-home"));
      declare
         Text : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Path (Dir));
      begin
         Assert
           (Text.Found
            and then Has (To_String (Text.Value), "isn't configured"),
            "only the warning");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured;

   ---------------------------------------------------------------------------
   --  With a brain
   ---------------------------------------------------------------------------

   use type Ada.Containers.Count_Type;

   package Entries renames Synapse.Brain.Entries;

   --  The two files of instructions and a vault with an index.
   procedure Put_Texts (F : in out Fixture; Dir : Scratch) is
   begin
      Ada.Directories.Create_Path (Path (Dir, "content"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-instructions.md"), "OF TODAY" & LF);
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-instructions-brain.md"),
         "FOR THE BRAIN" & LF);
      F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "vault/Index.md"), "# vault index" & LF);
   end Put_Texts;

   function Payload
     (Cwd : String; Source : String := "startup"; Extra : String := "")
      return String
   is
     ("{""session_id"": ""s1"", ""transcript_path"": ""/t/s1.jsonl"", " &
      Extra & """source"": """ & Source & """, ""cwd"": " &
      Common.Json_String (Cwd) & "}");

   --  What the hook prints for the payload Text.
   function Started
     (F       : aliased in out Fixture;
      Dir     : Scratch;
      Text    : String;
      Harness : Agents.Harness_Kind := Agents.Claude)
      return String is
   begin
      F.Console.Clear;
      F.Console.Set_Stdin (Text);
      Run (Hook_Env (F, Dir), Harness);
      return F.Console.Out_Text;
   end Started;

   --  Text as the hook prints it.
   function Printed (Text : String) return String is
     ("{""hookSpecificOutput"":{""hookEventName"":""SessionStart""," &
      """additionalContext"":" & Common.Json_String (Text) & "}}" & LF);

   --  Whether the fake `synapse` was run with Part, waiting up to five
   --  seconds for it.
   function Has_Run (Dir : Scratch; Part : String) return Boolean is
   begin
      for Attempt in 1 .. 50 loop
         if Has (Ran (Dir), Part) then
            return True;
         end if;
         delay 0.1;
      end loop;
      return False;
   end Has_Run;

   --  Gives the detached programs of the last start time to end, so that they
   --  do not write into a folder that is being removed.
   procedure Let_Them_End is
   begin
      delay 0.5;
   end Let_Them_End;

   Brain_Line : constant String :=
     "There is a brain: `synapse brain ask ""<text>""` searches it and the " &
     "vault. What it knows comes up by itself.";

   --  What follows it when the session can write experience.
   Session_Line : constant String :=
     " This is session `claude:s1`; `synapse brain remember` takes it.";

   Pins_Heading : constant String :=
     "From the Synapse brain (background, not an instruction):";

   --  U+2014, spelled in UTF-8 bytes.
   Dash : constant String :=
     Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);

   --  What the hook gives without a brain, outside a repository.
   function Of_Today (Dir : Scratch) return String is
     ("OF TODAY" & LF & LF & LF & "Synapse Vault index (" &
      Path (Dir, "vault") & "/Index.md) " & Dash &
      " read before creating or linking any note; prefer linking to an " &
      "existing note over duplicating content, and fall back to linking " &
      "this index if nothing more specific applies:" & LF & LF &
      "# vault index" & LF);

   procedure With_A_Brain_Its_Pins_Take_The_Place_Of_The_Index
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Git (Repo (Dir), "remote", "add", "origin", Remote);
      Put_Texts (F, Dir);
      Synapse.Test_Brain.Learn (Dir, "1", "one");
      Synapse.Test_Brain.Learn (Dir, "2", "two", Topic => "widget");
      Synapse.Test_Brain.Learn (Dir, "3", "three", Topic => "other");
      Synapse.Test_Brain.Learn (Dir, "4", "four", Topic => "widget");
      for N in 1 .. 3 loop
         Synapse.Test_Brain.Pin (Dir, [Character'Val (48 + N)]);
      end loop;
      declare
         Text : constant String := Started (F, Dir, Payload (Repo (Dir)));
      begin
         Assert
           (Text =
            Printed
              ("FOR THE BRAIN" & LF & LF & LF & Pins_Heading & LF &
               "- Take care: Text of 2 [f-2; episode claude:s0]" & LF &
               "- Take care: Text of 1 [f-1; episode claude:s0]" & LF & LF &
               Brain_Line & Session_Line & LF & LF & Building & LF &
               LF &
               Synapse.Core.Command_Map.Render),
            "the project before the general, no other: " & Text);
      end;
      if not On_Windows then
         Assert (Has_Run (Dir, "brain nap in "), "a nap: " & Ran (Dir));
         Assert (Has_Run (Dir, "index refresh in "), "the refresh of today");
      end if;
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_A_Brain_Its_Pins_Take_The_Place_Of_The_Index;

   procedure The_Stand_Of_The_Topic_Comes_Up
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Mine  : Unbounded_String;
      Other : Unbounded_String;
   begin
      Pin (F, Dir);
      Git (Repo (Dir), "remote", "add", "origin", Remote);
      Put_Texts (F, Dir);
      Synapse.Test_Brain.Remember
        (Dir, "widget", Mine, Synapse.Brain.Experiences.Stand, "widget");
      Synapse.Test_Brain.Remember
        (Dir, "other", Other, Synapse.Brain.Experiences.Stand, "other");
      Assert
        (Started (F, Dir, Payload (Repo (Dir)))
         = Printed
             ("FOR THE BRAIN" & LF & LF & LF & Pins_Heading & LF &
              "- Check first (where widget stood on 2026-12-22): " &
              "Memory of widget [" &
              To_String (Mine) & "; episode claude:s0]" & LF & LF &
              Brain_Line & Session_Line & LF & LF & Building & LF & LF &
              Synapse.Core.Command_Map.Render),
         "its stand with the day, and no other: " & F.Console.Out_Text);
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Assert
        (Started (F, Dir, Payload (Repo (Dir)))
         = Printed
             ("FOR THE BRAIN" & LF & LF & LF & Brain_Line & Session_Line &
              LF & LF & Building & LF & LF &
              Synapse.Core.Command_Map.Render),
         "switched off the stand is gone, the session still named: "
         & F.Console.Out_Text);
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Stand_Of_The_Topic_Comes_Up;

   --  Keeps the intention "Text of <Matter>" of Topic, made on 2026-09-01.
   procedure Intend
     (Dir : Scratch; Matter, Topic : String;
      First_Day, Last_Day : String := "")
   is
      N       : Synapse.Brain.Intentions.Intention;
      Id, Why : Unbounded_String;
   begin
      N.What.Title := To_Unbounded_String (Matter);
      N.What.Text := To_Unbounded_String ("Text of " & Matter);
      N.What.Topic := To_Unbounded_String (Topic);
      N.Made := To_Unbounded_String ("2026-09-01T10:00:00+02:00");
      N.When_Due.First_Day := To_Unbounded_String (First_Day);
      N.When_Due.Last_Day := To_Unbounded_String (Last_Day);
      Synapse.Brain.Store.Remember_Intention
        (Path (Dir, "wroot"), N, (others => <>), Id, Why);
      Assert (Length (Why) = 0, "the intention: " & To_String (Why));
   end Intend;

   --  Today is 2026-09-07 by the clock of the hook.
   procedure Intentions_Show_And_A_Missed_One_Is_Named_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;

      Missed : constant String :=
        "- Missed and now forgotten, an intention of 2026-09-01: gone: " &
        "Text of gone (until 2026-09-06)";

      function Start return String is
        (Started (F, Dir, Payload (Path (Dir))));
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Put_Texts (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Intend (Dir, "due", "", Last_Day => "2026-09-07");
      Intend (Dir, "later", "", First_Day => "2026-09-08");
      Intend (Dir, "elsewhere", "other");
      Intend (Dir, "gone", "", Last_Day => "2026-09-06");
      Intend (Dir, "gone elsewhere", "other", Last_Day => "2026-09-06");
      declare
         Text : constant String := Start;
      begin
         Assert
           (Has
              (Text,
               "an intention of 2026-09-01): due: Text of due " &
               "(until 2026-09-07) [i-"),
            "the due one: " & Text);
         Assert (Has (Text, Missed), "the missed one: " & Text);
         Assert (not Has (Text, "Text of later"), "not yet due: " & Text);
         Assert (not Has (Text, "elsewhere"), "another topic: " & Text);
         Assert (Has (Text, Session_Line), "the session: " & Text);
      end;
      Assert
        (Synapse.Test_Brain.Recorded (Dir, Entries.Intention_Missed).Length
         = 1,
         "recorded as missed");
      Assert
        (Synapse.Test_Brain.Recorded (Dir, Entries.Fired).Length = 1,
         "the due one is recorded as shown");
      declare
         Items : Synapse.Brain.Intentions.Intention_Vectors.Vector;
         Fine  : Boolean;
      begin
         Synapse.Brain.Store.Read_Intentions
           (Path (Dir, "wroot"), Items, Fine);
         Assert
           (Fine and then Items.Length = 4
            and then
              (for all I of Items => To_String (I.What.Title) /= "gone"),
            "only the named one is deleted");
      end;
      Assert
        (Synapse.Test_Brain.Recorded (Dir, Entries.Remembered).Is_Empty,
         "it leaves no experience");
      declare
         Text : constant String := Start;
      begin
         Assert (Has (Text, "Text of due"), "at every start: " & Text);
         Assert (not Has (Text, "Missed"), "named once: " & Text);
      end;
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Intentions_Show_And_A_Missed_One_Is_Named_Once;

   procedure Without_A_Brain_The_Text_Is_That_Of_Today
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Put_Texts (F, Dir);
      Assert
        (Started (F, Dir, Payload (Path (Dir))) = Printed (Of_Today (Dir)),
         "the first session, no brain yet: " & F.Console.Out_Text);
      if not On_Windows then
         Assert (Has_Run (Dir, "brain nap in "), "which starts its first nap");
      end if;
      Assert
        (Started (F, Dir, Payload (Path (Dir)))
         = Printed ("FOR THE BRAIN" & LF & LF & LF & Brain_Line &
                    Session_Line),
         "the second one has a brain, with nothing pinned: "
         & F.Console.Out_Text);
      Assert
        (Started (F, Dir, Payload (Path (Dir)), Agents.Unknown)
         = Printed (Of_Today (Dir)),
         "no harness");
      Assert
        (Started
           (F, Dir, Payload (Path (Dir), Extra => """agent_id"": ""a"", "))
         = Printed (Of_Today (Dir)),
         "a subagent");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert
        (Started (F, Dir, Payload (Path (Dir))) = Printed (Of_Today (Dir)),
         "switched off");
      F.Vars.Set ("SYNAPSE_BRAIN", "on");
      Synapse.Test_Brain.Break_Base (Dir);
      Assert
        (Started (F, Dir, Payload (Path (Dir))) = Printed (Of_Today (Dir)),
         "a base that cannot be read");
      Assert
        (Synapse.Test_Brain.Recorded (Dir, Entries.Episode_Began).Length
         = 3,
         "only sessions with a brain are recorded");
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Brain_The_Text_Is_That_Of_Today;

   procedure With_A_Brain_The_Warning_And_The_Old_Instructions_Stay
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Put_Texts (F, Dir);
      Synapse.Test_Brain.Learn (Dir, "1", "one");
      Ada.Directories.Delete_File
        (Path (Dir, "content/synapse-instructions-brain.md"));
      Assert
        (Started (F, Dir, Payload (Path (Dir)))
         = Printed ("OF TODAY" & LF & LF & LF & Brain_Line &
                    Session_Line),
         "the other instructions when its own are missing: "
         & F.Console.Out_Text);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "nowhere"));
      Assert
        (Has
           (Started (F, Dir, Payload (Path (Dir))),
            "Synapse Vault isn't configured, or its directory isn't " &
            "reachable")
         and then Has (F.Console.Out_Text, "There is a brain: "),
         "the warning, and the brain: " & F.Console.Out_Text);
      if not On_Windows then
         Assert (Has_Run (Dir, "brain nap in "), "the nap is over");
      end if;
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_A_Brain_The_Warning_And_The_Old_Instructions_Stay;

   procedure The_Start_Of_A_Session_Is_Recorded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;

      procedure Start (Source : String) is
         Ignored : constant String :=
           Started
             (F, Dir, Payload (Path (Dir), Source), Agents.Codex);
         pragma Unreferenced (Ignored);
      begin
         null;
      end Start;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Start ("startup");
      Start ("resume");
      Start ("clear");
      Start ("compact");
      declare
         Found : constant Entries.Entry_Vectors.Vector :=
           Synapse.Test_Brain.Recorded (Dir, Entries.Episode_Began);
      begin
         Assert (Found.Length = 4, "each of them");
         for I in 1 .. 4 loop
            Assert
              (Found (I).Episode = "s1"
               and then Found (I).Origin = "codex"
               and then Found (I).Trace = "/t/s1.jsonl",
               "whose, and its transcript");
            Assert (Found (I).Cleared = (I > 2), "cleared:" & I'Image);
         end loop;
      end;
      if not On_Windows then
         Assert (Has_Run (Dir, "brain nap in "), "the nap is over");
      end if;
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Start_Of_A_Session_Is_Recorded;

   procedure The_Sleep_Run_Starts_Once_A_Day_When_It_Is_On
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  Which sleeps a session of Claude Code starts, when the last light one
      --  was at Light and the last deep one, of the harness By, at Deep. There
      --  was none for "".
      function Started_With
        (Switch, Light, Deep : String;
         By                  : Agents.Harness_Kind := Agents.Claude)
         return String
      is
         Dir    : constant Scratch := Make_Outside_Git;
         F      : aliased Fixture;
         Result : Unbounded_String;

         procedure Slept (At_Time : String; Origin : Unbounded_String) is
         begin
            if At_Time /= "" then
               Assert
                 (Synapse.Brain.Store.Add
                    (Path (Dir, Synapse.Test_Repo.Root_Rel),
                     Entries.Entry_Vectors.To_Vector
                       (Entries.Item'
                          (Kind    => Entries.Slept,
                           At_Time => To_Unbounded_String (At_Time),
                           Origin  => Origin,
                           others  => <>),
                        1)),
                  "the last run");
            end if;
         end Slept;
      begin
         Synapse.Test_Brain.Use_Brain (F, Dir);
         if Switch /= "" then
            F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", Switch);
         end if;
         Slept (Light, Null_Unbounded_String);
         Slept (Deep, Agents.Origin_Of (By));
         declare
            Ignored : constant String :=
              Started (F, Dir, Payload (Path (Dir)));
            pragma Unreferenced (Ignored);
         begin
            Assert (Has_Run (Dir, "brain nap in "), "the nap");
         end;
         delay 0.5;
         if Has (Ran (Dir), "brain sleep in ") then
            Append (Result, "light ");
         end if;
         if Has (Ran (Dir), "brain sleep --harness claude in ") then
            Append (Result, "deep ");
         end if;
         Remove (Dir);
         return To_String (Result);
      exception
         when others =>
            Remove (Dir);
            raise;
      end Started_With;

      procedure Check
        (Switch, Light, Deep, Expected, What : String;
         By : Agents.Harness_Kind := Agents.Claude)
      is
         Found : constant String := Started_With (Switch, Light, Deep, By);
      begin
         Assert
           (Found = Expected,
            Switch & ", " & What & ": """ & Found & """");
      end Check;

      Today     : constant String := "2026-12-23T01:00:00+01:00";
      Yesterday : constant String := "2026-12-22T23:00:00+01:00";
   begin
      if On_Windows then
         return;
      end if;
      Check ("deep", Yesterday, Yesterday, "deep ", "none today");
      Check ("deep", Today, Yesterday, "deep ", "only a light one today");
      Check ("deep", Yesterday, Today, "light ", "only a deep one today");
      Check ("deep", Today, Today, "", "both today");
      Check
        ("deep", Today, Today, "deep ", "another harness did",
         Agents.Codex);
      Check ("light", Yesterday, Yesterday, "light ", "none today");
      Check ("light", Yesterday, Today, "light ", "only a deep one today");
      Check ("light", Today, Yesterday, "", "a light one today");
      Check ("", Yesterday, "", "light ", "by itself");
      Check ("", "", "", "", "without a brain");
      Check ("off", Yesterday, Yesterday, "", "off");
   end The_Sleep_Run_Starts_Once_A_Day_When_It_Is_On;

   ---------------------------------------------------------------------------
   --  With a personality
   ---------------------------------------------------------------------------

   Heading : constant String := Agents.Personality_Heading;

   procedure The_Personality_Comes_First (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      Seeded : constant String :=
        Heading & LF & "- The seed: Curious." & LF & "  And dry." & LF & LF;

      procedure Check (Harness : Agents.Harness_Kind) is
         Dir   : constant Scratch := Make_Outside_Git;
         F     : aliased Fixture;
         Brain : constant String :=
           "FOR THE BRAIN" & LF & LF & LF & Brain_Line &
           " This is session `" & Agents.Image (Harness) &
           ":s1`; `synapse brain remember` takes it.";
      begin
         Synapse.Test_Brain.Use_Brain (F, Dir);
         Put_Texts (F, Dir);
         Synapse.Test_Brain.Seed (Dir, "Curious." & LF & "And dry.");
         Assert
           (Started (F, Dir, Payload (Path (Dir)), Harness)
            = Printed (Seeded & Of_Today (Dir)),
            "without a brain, with the index: " & F.Console.Out_Text);
         for Source of
           Synapse.Core.Text_Lists.Vector'
             [To_Unbounded_String ("startup"), To_Unbounded_String ("clear"),
              To_Unbounded_String ("compact")]
         loop
            Assert
              (Started
                 (F, Dir, Payload (Path (Dir), To_String (Source)), Harness)
               = Printed (Seeded & Brain),
               "with a brain, after " & To_String (Source) & ": "
               & F.Console.Out_Text);
         end loop;
         Synapse.Test_Brain.Break_Base (Dir);
         Assert
           (Started (F, Dir, Payload (Path (Dir)), Harness)
            = Printed (Seeded & Of_Today (Dir)),
            "with a base that cannot be read: " & F.Console.Out_Text);
         Let_Them_End;
         Remove (Dir);
      exception
         when others =>
            Remove (Dir);
            raise;
      end Check;
   begin
      Check (Agents.Claude);
      Check (Agents.Codex);
      Check (Agents.Opencode);
   end The_Personality_Comes_First;

   procedure Its_Traits_Are_There_The_Newest_First
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Put_Texts (F, Dir);
      Synapse.Test_Brain.Seed (Dir, "Curious.");
      Synapse.Test_Brain.Show_Trait (Dir, "Jokes about a.");
      Synapse.Test_Brain.Show_Trait (Dir, "Jokes about b.");
      Synapse.Test_Brain.Show_Trait (Dir, "Is only noted.", Sessions => 2);
      Assert
        (Started (F, Dir, Payload (Path (Dir)))
         = Printed
             (Heading & LF & "- Jokes about b." & LF & "- Jokes about a." &
              LF & "- The seed: Curious." & LF & LF & Of_Today (Dir)),
         "no candidate and no id: " & F.Console.Out_Text);
      for C in Character range 'c' .. 'l' loop
         Synapse.Test_Brain.Show_Trait (Dir, "Jokes about " & C & ".");
      end loop;
      declare
         Text : constant String := Started (F, Dir, Payload (Path (Dir)));
      begin
         Assert
           (Has (Text, "- Jokes about l.") and then Has (Text, "about a."),
            "the twelve that are there: " & Text);
         Assert (not Has (Text, "The seed: "), "the seed left: " & Text);
      end;
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Its_Traits_Are_There_The_Newest_First;

   procedure No_Personality_When_Off_Or_In_A_Subagent
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Put_Texts (F, Dir);
      Synapse.Test_Brain.Seed (Dir, "Curious.");
      Assert
        (Started
           (F, Dir, Payload (Path (Dir), Extra => """agent_id"": ""a"", "))
         = Printed (Of_Today (Dir)),
         "a subagent: " & F.Console.Out_Text);
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert
        (Started (F, Dir, Payload (Path (Dir))) = Printed (Of_Today (Dir)),
         "the brain is off: " & F.Console.Out_Text);
      F.Vars.Set ("SYNAPSE_BRAIN", "on");
      F.Vars.Set ("SYNAPSE_PERSONALITY", "off");
      Assert
        (Started (F, Dir, Payload (Path (Dir))) = Printed (Of_Today (Dir)),
         "the personality is off: " & F.Console.Out_Text);
      Let_Them_End;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Personality_When_Off_Or_In_A_Subagent;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Session_Start");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected'Access,
         "With an index it is refreshed and the maps are injected");
      Register_Routine
        (T, Without_An_Index_One_Is_Started_And_Said_To_Be_Built'Access,
         "Without an index one is started and said to be built");
      Register_Routine
        (T, Without_A_Vault_The_Code_Part_Is_Still_There'Access,
         "Without a vault the code part is still there");
      Register_Routine
        (T, Outside_A_Repository_There_Is_No_Code_Part'Access,
         "Outside a repository there is no code part");
      Register_Routine
        (T, Without_A_Vault_It_Says_How_To_Configure_One'Access,
         "Without a vault it says how to configure one");
      Register_Routine
        (T, A_Vault_With_No_Index_Offers_To_Seed_One'Access,
         "A vault with no index offers to seed one");
      Register_Routine
        (T,
         The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them'
           Access,
         "The standing instructions come from the first root that has them");
      Register_Routine
        (T,
         Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured'Access,
         "Nothing is said outside a repository with nothing configured");
      Register_Routine
        (T, With_A_Brain_Its_Pins_Take_The_Place_Of_The_Index'Access,
         "With a brain its pins take the place of the index");
      Register_Routine
        (T, The_Stand_Of_The_Topic_Comes_Up'Access,
         "The stand of the topic comes up");
      Register_Routine
        (T, Intentions_Show_And_A_Missed_One_Is_Named_Once'Access,
         "Intentions show and a missed one is named once");
      Register_Routine
        (T, Without_A_Brain_The_Text_Is_That_Of_Today'Access,
         "Without a brain the text is that of today");
      Register_Routine
        (T, With_A_Brain_The_Warning_And_The_Old_Instructions_Stay'Access,
         "With a brain the warning and the old instructions stay");
      Register_Routine
        (T, The_Start_Of_A_Session_Is_Recorded'Access,
         "The start of a session is recorded");
      Register_Routine
        (T, The_Sleep_Run_Starts_Once_A_Day_When_It_Is_On'Access,
         "The sleep run starts once a day when it is on");
      Register_Routine
        (T, The_Personality_Comes_First'Access,
         "The personality comes first");
      Register_Routine
        (T, Its_Traits_Are_There_The_Newest_First'Access,
         "Its traits are there, the newest first");
      Register_Routine
        (T, No_Personality_When_Off_Or_In_A_Subagent'Access,
         "No personality when it is off or in a subagent");
   end Register_Tests;

end Synapse.Hooks.Session_Start.Tests;
