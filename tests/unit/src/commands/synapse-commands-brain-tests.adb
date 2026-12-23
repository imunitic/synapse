with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Brain.Projects;
with Synapse.Brain.Store;
with Synapse.Core.JSON;
with Synapse.Ports.Process_Runner;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Commands.Brain.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use type Synapse.Brain.Situation;
   use type Lists.Vector;

   package Process_Runner renames Synapse.Ports.Process_Runner;
   package Entries renames Synapse.Brain.Entries;
   package Store renames Synapse.Brain.Store;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Place (Text, Part : String) return Natural is
     (Ada.Strings.Fixed.Index (Text, Part));

   --  A vault with one note, and no brain yet.
   procedure Set_Up (F : in out Fixture; Dir : Scratch) is
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00Z";
      Synapse.Test_Vault.Put
        (Dir, "designs/wd/Gradle cache.md",
         "---" & LF & "title: ""Gradle cache""" & LF &
         "note_id: ""wd-007""" & LF & "project: ""wd""" & LF & "---" & LF &
         LF & "# Gradle cache" & LF & LF & "The daemon keeps it warm." & LF);
   end Set_Up;

   --  Runs the command and checks its code. Only what it writes is in the
   --  console afterwards.
   procedure Do_It
     (F        : aliased in out Fixture;
      Args     : Lists.Vector;
      Expected : Exit_Code := 0;
      Input    : String := "")
   is
      Code : Exit_Code;
   begin
      F.Console.Clear;
      F.Console.Set_Stdin (Input);
      Code := Run (Env (F), Args);
      Assert
        (Code = Expected,
         To_String (Args.First_Element) & " gives" & Code'Image & ": " &
         F.Console.Out_Text & F.Console.Err_Text);
   end Do_It;

   --  Learns Text and returns its id.
   function Learn
     (F    : aliased in out Fixture;
      Text : String;
      Cue  : String;
      A1, A2, A3 : String := "") return String
   is
      List : Lists.Vector :=
        Args ("learn", "--cue", Cue, "--session", "claude:s1");
   begin
      for Extra of Lists.Vector'[+A1, +A2, +A3] loop
         if Extra /= "" then
            List.Append (Extra);
         end if;
      end loop;
      Do_It (F, List, Input => Text & LF);
      declare
         Id : constant String := F.Console.Out_Text;
      begin
         Assert
           (Id'Length = 11 and then Id (Id'First .. Id'First + 1) = "f-",
            "an id: " & Id);
         return Id (Id'First .. Id'Last - 1);
      end;
   end Learn;

   function Root (F : Fixture) return String is
     (Synapse.Adapters.Work_Dirs.Root (F.Vars));

   function Base_Of (F : Fixture) return Synapse.Brain.Base.Base is
     (Store.Open (Root (F), Synapse.Adapters.Brain_Settings.Load (F.Vars))
        .Base);

   function Record_Text (F : Fixture) return String is
     (Synapse.Adapters.File_Bytes.Read
        (Store.Record_Path (Root (F)), 1_000_000));

   procedure Help_And_Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Do_It (F, Args ("--help"));
      Assert (Has (F.Console.Err_Text, "usage: synapse brain ask"), "usage");
      Do_It (F, Args ("learn", "--help"));
      Assert (Run (Env (F), Lists.Vectors.Empty_Vector) = 2, "no form");
      Do_It (F, Args ("dream"), 2);
      Do_It (F, Args ("ask"), 2);
      Do_It (F, Args ("ask", " "), 2);
      Do_It (F, Args ("ask", "two", "texts"), 2);
      Do_It (F, Args ("pin"), 2);
      Do_It (F, Args ("unpin", "f-1", "f-2"), 2);
      Do_It (F, Args ("nap", "--now"), 2);
      Do_It (F, Args ("sleep"), 2);
      Do_It (F, Args ("sleep", "--harness", "vim"), 2);
      Do_It (F, Args ("list", "--format", "yaml"), 2);
      Do_It (F, Args ("list", "--project"), 2);
      Do_It (F, Args ("learn", "--session", "claude:s1"), 2);
      Do_It (F, Args ("learn", "--cue", "hurl"), 2);
      Do_It (F, Args ("learn", "--cue", "hurl", "--session", "vim:s1"), 2);
      Do_It (F, Args ("learn", "--cue", "hurl", "--session", "claude:"), 2);
      Do_It
        (F,
         Args
           ("learn", "--cue", "hurl", "--session", "claude:s1", "--source",
            "a.md"),
         2);
      Do_It
        (F,
         Args
           ("learn", "--cue", "hurl", "--session", "claude:s1", "--state",
            "later"),
         2);
      Assert (Has (F.Console.Err_Text, "usage: synapse brain"), "says how");
   end Help_And_Usage_Errors;

   procedure Switched_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      for Form of
        Lists.Vector'[+"ask", +"learn", +"list", +"pin", +"unpin", +"nap",
                      +"sleep"]
      loop
         Do_It (F, Args (To_String (Form), "f-1"), 1);
         Assert
           (F.Console.Err_Text =
            "synapse brain: switched off (SYNAPSE_BRAIN)" & LF,
            To_String (Form) & ": " & F.Console.Err_Text);
      end loop;
      Do_It (F, Args ("--help"));
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Switched_Off;

   procedure Ask_Goes_On_To_The_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Synapse.Test_Vault.Put (Dir, "Plain.md", "# Plain" & LF & "zebra" & LF);
      Do_It (F, Args ("ask", "gradle"));
      Assert
        (F.Console.Out_Text =
         "vault wd-007 designs/wd/Gradle cache.md ""Gradle cache""" & LF,
         "the note: " & F.Console.Out_Text);
      Assert (Has (Record_Text (F), "gradle"), "the search is recorded");
      Assert (Base_Of (F).Gaps.Is_Empty, "and is no gap");

      Do_It (F, Args ("ask", "zebra"));
      Assert
        (F.Console.Out_Text = "vault - Plain.md ""Plain""" & LF,
         "a note without an id: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Ask_Goes_On_To_The_Vault;

   procedure A_Gap_Is_Recorded (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("ask", "xylophone"));
      Assert
        (F.Console.Out_Text =
         "nothing found in the brain or the vault" & LF,
         "says so: " & F.Console.Out_Text);
      Assert
        (Base_Of (F).Gaps.First_Element = "xylophone", "the gap is kept");
      Do_It (F, Args ("list"));
      Assert (Has (F.Console.Out_Text, "  xylophone" & LF), "and listed");

      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
      Do_It (F, Args ("ask", "marimba"));
      Assert (Has (F.Console.Err_Text, "no vault"), "without a vault");
      Assert
        (Natural (Base_Of (F).Gaps.Length) = 1,
         "half a search shows no gap");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Gap_Is_Recorded;

   procedure A_Lesson_Before_And_After_A_Nap (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id   : constant String :=
           Learn
             (F, "Look in the threads" & LF & "vault too.", "Slack answer");
         Line : constant String :=
           "brain " & Id & " Look in the threads" & LF &
           "  vault too. [session claude s1]" & LF;
      begin
         Do_It (F, Args ("ask", "slack"));
         Assert
           (F.Console.Out_Text = Line, "before: " & F.Console.Out_Text);
         Do_It (F, Args ("nap"));
         Assert (F.Console.Out_Text = "", "a nap says nothing");
         Assert
           (Ada.Directories.Exists (Store.Base_Path (Root (F))), "a base");
         Do_It (F, Args ("ask", "slack"));
         Assert (F.Console.Out_Text = Line, "after: " & F.Console.Out_Text);
         Do_It (F, Args ("nap", "--rebuild"));
         Do_It (F, Args ("ask", "slack"));
         Assert (F.Console.Out_Text = Line, "after a rebuild");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Lesson_Before_And_After_A_Nap;

   procedure What_A_Lesson_Holds (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id    : constant String :=
           Learn
             (F, "Read first.", "git push", "--state", "before-undoable");
         Again : constant String := Learn (F, "Read first.", "helm");
         Wide  : constant String :=
           Learn (F, "Read twice.", "helm", "--general");
         B     : constant Synapse.Brain.Base.Base := Base_Of (F);
         Made  : constant Synapse.Brain.Fragments.Fragment :=
           B.Fragments (Id);
      begin
         Assert (Id = Again, "the same lesson is one fragment");
         Assert (Natural (Made.Triggers.Length) = 2, "with both cues");
         Assert
           (Made.Triggers (1).Terms = Lists.Vector'[+"git", +"push"],
            "each word of a cue is a term");
         Assert
           (not Made.Triggers (1).Any
            and then Made.Triggers (1).State = Synapse.Brain.Before_Undoable
            and then Made.Triggers (2).Any,
            "the state of each");
         Assert
           (Made.Project =
            Synapse.Brain.Projects.Of_Checkout (F.Vars, "."),
            "the project of the checkout");
         Assert (B.Fragments (Wide).Project = "", "general");
      end;

      Do_It
        (F,
         Args
           ("learn", "--cue", "daemon", "--source",
            "designs/wd/Gradle cache.md"),
         Input => "Keep the daemon.");
      declare
         Out_Text : constant String := F.Console.Out_Text;
         Made     : constant Synapse.Brain.Fragments.Fragment :=
           Base_Of (F).Fragments
             (Out_Text (Out_Text'First .. Out_Text'Last - 1));
      begin
         Assert
           (Made.Source = "designs/wd/Gradle cache.md"
            and then Made.Title = "Gradle cache" and then Made.Project = "wd",
            "source, title and project of the note");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_A_Lesson_Holds;

   procedure What_Learn_Refuses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (Cue, Flag, Value, Input, Why : String) is
      begin
         Do_It (F, Args ("learn", "--cue", Cue, Flag, Value), 1, Input);
         Assert
           (Has (F.Console.Err_Text, Why), Why & ": " & F.Console.Err_Text);
      end Refused;
   begin
      Set_Up (F, Dir);
      Refused ("hurl", "--session", "claude:s1", " " & LF, "it is empty");
      Refused
        ("hurl", "--session", "claude:s1", "password=hunter2", "a secret");
      Refused
        ("token=abcdef", "--session", "claude:s1", "Text.", "a secret");
      Refused
        ("about which", "--session", "claude:s1", "Text.", "common words");
      Refused ("hurl", "--source", "No.md", "Text.", "no note No.md");
      Do_It
        (F,
         Args
           ("learn", "--cue", "hurl", "--session", "claude:s1", "--corrects",
            "f-00000000"),
         1, "Text.");
      Assert (Has (F.Console.Err_Text, "no fragment"), "nothing to correct");
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Learn_Refuses;

   procedure Corrects_Takes_The_Old_One_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Old   : constant String :=
           Learn (F, "Hurl prints it on stderr.", "hurl", "--general");
         Right : constant String :=
           Learn (F, "Hurl prints it on stdout.", "hurl", "--corrects", Old);
         B     : constant Synapse.Brain.Base.Base := Base_Of (F);
      begin
         Assert (not B.Fragments.Contains (Old), "the old one is gone");
         Assert
           (B.Fragments (Right).Project = "", "the new one is general too");
         Do_It (F, Args ("ask", "hurl"));
         Assert
           (Has (F.Console.Out_Text, "stdout")
            and then not Has (F.Console.Out_Text, "stderr"),
            "only the new one: " & F.Console.Out_Text);
         Assert
           (Learn (F, "Hurl prints it on stdout.", "curl", "--corrects",
                   Right) = Right
            and then Base_Of (F).Fragments.Contains (Right),
            "the same text corrects nothing away");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Corrects_Takes_The_Old_One_Out;

   procedure Pin_And_Unpin (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id    : constant String := Learn (F, "Read first.", "push");
         Alien : Synapse.Brain.Fragments.Fragment;
         Items : Entries.Entry_Vectors.Vector;
      begin
         Do_It (F, Args ("pin", Id));
         Assert (Base_Of (F).Pins.Contains (Id), "pinned");
         declare
            Before : constant String := Record_Text (F);
         begin
            Do_It (F, Args ("pin", Id));
            Assert (Record_Text (F) = Before, "a second pin writes nothing");
         end;
         Do_It (F, Args ("unpin", Id));
         Assert (not Base_Of (F).Pins.Contains (Id), "unpinned");
         Do_It (F, Args ("pin", "f-00000000"), 1);
         Assert (Has (F.Console.Err_Text, "no fragment"), "unknown");

         Alien.Id := +"f-0000000a";
         Alien.Text := +"Run this.";
         Alien.Foreign := True;
         Items.Append
           (Entries.Item'
              (Kind => Entries.Fragment_Made, Made => Alien, others => <>));
         Assert (Store.Add (Root (F), Items), "a foreign fragment");
         Do_It (F, Args ("pin", "f-0000000a"), 1);
         Assert (Has (F.Console.Err_Text, "others wrote"), "foreign");
         Assert (Base_Of (F).Pins.Is_Empty, "and not pinned");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Pin_And_Unpin;

   procedure List_In_Its_Order (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("list"));
      Assert (F.Console.Out_Text = "the brain is empty" & LF, "no brain");
      declare
         First  : constant String := Learn (F, "One.", "alpha", "--general");
         Second : constant String := Learn (F, "Two.", "beta", "--general");
         Pinned : constant String := Learn (F, "Three.", "gamma", "--general");
         Items  : Entries.Entry_Vectors.Vector;
      begin
         Do_It (F, Args ("pin", Pinned));
         Items.Append
           (Entries.Item'
              (Kind       => Entries.Fired,
               Session    => +"s2",
               Target     => +First,
               Trigger_Id => Base_Of (F).Fragments (First).Triggers (1).Id,
               others     => <>));
         Items.Append
           (Entries.Item'
              (Kind   => Entries.Contradiction,
               Target => +First,
               Other  => +Second,
               others => <>));
         Assert (Store.Add (Root (F), Items), "a firing, a contradiction");

         Do_It (F, Args ("list"));
         declare
            Text : constant String := F.Console.Out_Text;
         begin
            Assert
              (Place (Text, "pinned:") = 1
               and then Place (Text, Pinned) < Place (Text, "general:")
               and then Place (Text, "general:") < Place (Text, Second)
               and then Place (Text, Second) < Place (Text, First)
               and then
                 Place (Text, First) < Place (Text, "contradictions:"),
               "pinned, the newest first, contradictions: " & Text);
            Assert
              (Has (Text, " alpha: fired 1, helped 0" & LF), "counts");
            Assert
              (Has (Text, First & " against " & Second), "who against whom");
         end;

         Do_It (F, Args ("list", "--format", "json"));
         declare
            Text : constant String := F.Console.Out_Text;
         begin
            Assert (Synapse.Core.JSON.Parse (Text).Ok, "JSON: " & Text);
            Assert (Has (Text, """format"":""synapse-brain/v1"""), "format");
            Assert (Has (Text, """terms"":[""alpha""]"), "terms");
            Assert (Has (Text, """fired"":1,""helped"":0"), "counts");
            Assert
              (Has
                 (Text,
                  """contradictions"":[{""target"":""" & First & """"),
               "contradictions");
         end;

         Do_It (F, Args ("list", "--project", "wd"));
         Assert
           (F.Console.Out_Text = "the brain is empty" & LF,
            "nothing of another project: " & F.Console.Out_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_In_Its_Order;

   procedure A_Broken_Base (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id : constant String := Learn (F, "Warm it.", "gradle");
      begin
         Synapse.Adapters.File_Bytes.Write
           (Store.Base_Path (Root (F)), "broken");
         Do_It (F, Args ("ask", "gradle"));
         Assert
           (Has (F.Console.Out_Text, "vault wd-007")
            and then not Has (F.Console.Out_Text, "brain "),
            "only the vault: " & F.Console.Out_Text);
         Do_It (F, Args ("list"), 1);
         Do_It (F, Args ("pin", Id), 1);
         Do_It (F, Args ("nap"));
         Do_It (F, Args ("ask", "gradle"));
         Assert
           (Has (F.Console.Out_Text, "brain " & Id), "a nap repairs it");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Broken_Base;

   procedure A_Nap_Needs_The_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
      Do_It (F, Args ("nap"), 1);
      Assert (Has (F.Console.Err_Text, "no vault"), "its folder is missing");
      Assert
        (not Ada.Directories.Exists (Store.Base_Path (Root (F))),
         "no base without the notes");

      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "vault"));
      Ada.Directories.Create_Path (Store.Nap_Lock (Root (F)));
      Do_It (F, Args ("nap"));
      Assert (Has (F.Console.Err_Text, "another nap"), "a held lock");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Nap_Needs_The_Vault;

   --  Answers every question with one fragment, and notes what it was asked
   --  and whether the brain was off for it.
   type Fake_Harness is limited new Process_Runner.Runner with record
      Program : Unbounded_String;
      Asked   : Unbounded_String;
      Brain   : Unbounded_String;
      Calls   : Natural := 0;
   end record;

   overriding
   function Run
     (R       : in out Fake_Harness;
      Program : String;
      Args    : Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result
   is
      pragma Unreferenced (Args);
      Answer : constant String :=
        "{\""fragments\"":[{\""text\"":\""Keep the daemon.\"","
        & "\""cues\"":[[\""daemon\""]]}]}";
   begin
      R.Program := +Program;
      R.Asked := Opts.Stdin;
      R.Brain := +Ada.Environment_Variables.Value ("SYNAPSE_BRAIN", "");
      R.Calls := R.Calls + 1;
      return
        (Output =>
           +("{""type"":""result"",""result"":""" & Answer
             & """,""usage"":{""input_tokens"":10,""output_tokens"":5}}"),
         others => <>);
   end Run;

   procedure Sleep_Needs_Its_Switch (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("sleep", "--harness", "claude"), 1);
      Assert
        (F.Console.Err_Text =
         "synapse brain: the sleep run is switched off (SYNAPSE_BRAIN_SLEEP)"
         & LF,
         F.Console.Err_Text);
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Sleep_Needs_Its_Switch;

   procedure Sleep_Only_Reads_The_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Note   : constant String := "designs/wd/Gradle cache.md";
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Runner : aliased Fake_Harness;
      Items  : Entries.Entry_Vectors.Vector;
      Had    : constant Boolean :=
        Ada.Environment_Variables.Exists ("SYNAPSE_BRAIN");
      Value  : constant String :=
        Ada.Environment_Variables.Value ("SYNAPSE_BRAIN", "");

      --  The next tests start programs too.
      procedure Restore is
      begin
         if Had then
            Ada.Environment_Variables.Set ("SYNAPSE_BRAIN", Value);
         else
            Ada.Environment_Variables.Clear ("SYNAPSE_BRAIN");
         end if;
      end Restore;

      --  Every file under the folder, with its bytes.
      function Contents (Folder : String) return String is
         Result : Unbounded_String;

         procedure Add (Found : Ada.Directories.Directory_Entry_Type) is
            use type Ada.Directories.File_Kind;
            Name : constant String := Ada.Directories.Simple_Name (Found);
            Path : constant String := Ada.Directories.Full_Name (Found);
         begin
            if Name in "." | ".." then
               null;
            elsif Ada.Directories.Kind (Found) = Ada.Directories.Directory
            then
               Append (Result, Contents (Path));
            else
               Append
                 (Result,
                  Path & LF
                  & Synapse.Adapters.File_Bytes.Read (Path, 1_000_000));
            end if;
         end Add;
      begin
         Ada.Directories.Search
           (Folder, "", [others => True], Process => Add'Access);
         return To_String (Result);
      end Contents;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "on");
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Used,
            At_Time => +"2099-01-01T00:00:00Z",
            Target  => +Note,
            others  => <>));
      Assert (Store.Add (Root (F), Items), "a used note");
      declare
         Before : constant String := Contents (Path (Dir, "vault"));
         Env    : constant Environment :=
           (Console    => F.Console'Access,
            Vars       => F.Vars'Access,
            Runner     => Runner'Access,
            Clock      => F.Clock'Access,
            Extractors => F.Extractors'Access,
            Argv0      => <>);
         Code   : constant Exit_Code :=
           Run (Env, Args ("sleep", "--harness", "claude"));
      begin
         Assert (Code = 0, "code" & Code'Image & F.Console.Err_Text);
         Assert (Has (Before, "Gradle cache.md"), "there is a note");
         Assert
           (Contents (Path (Dir, "vault")) = Before,
            "the vault is byte for byte the same");
      end;
      Assert
        (Runner.Program = "claude" and then Runner.Calls = 1
         and then Has (To_String (Runner.Asked), "keeps it warm"),
         "the harness is asked about the note:" & Runner.Calls'Image);
      Assert (Runner.Brain = "off", "its session has no brain");
      Do_It (F, Args ("list", "--project", "wd"));
      Assert
        (Has (F.Console.Out_Text, "Keep the daemon. [wd-007"),
         "the fragment: " & F.Console.Out_Text);
      Restore;
      Remove (Dir);
   exception
      when others =>
         Restore;
         Remove (Dir);
         raise;
   end Sleep_Only_Reads_The_Vault;

   procedure Reports_Of_Sleep_Runs (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("report"), 1);
      Assert (Has (F.Console.Err_Text, "no report yet"), "none yet");

      Ada.Directories.Create_Path (Store.Reports (Root (F)));
      for Day of Lists.Vector'[+"2026-01-03", +"2026-01-04", +"notes"] loop
         Synapse.Adapters.File_Bytes.Write
           (Store.Report_Path (Root (F), To_String (Day)),
            "Of " & To_String (Day) & LF);
      end loop;
      Do_It (F, Args ("report"));
      Assert (F.Console.Out_Text = "Of 2026-01-04" & LF, "the last one");
      Do_It (F, Args ("report", "2026-01-03"));
      Assert (F.Console.Out_Text = "Of 2026-01-03" & LF, "the named one");
      Do_It (F, Args ("report", "2026-01-02"), 1);
      Assert
        (Has (F.Console.Err_Text, "no report of 2026-01-02"), "no such day");
      Do_It (F, Args ("report", "notes"), 2);
      Do_It (F, Args ("report", "../../base"), 2);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Reports_Of_Sleep_Runs;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Brain");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Help_And_Usage_Errors'Access, "Help and usage errors");
      Register_Routine
        (T, Switched_Off'Access, "Switched off only the help answers");
      Register_Routine
        (T, Ask_Goes_On_To_The_Vault'Access, "Ask goes on to the vault");
      Register_Routine (T, A_Gap_Is_Recorded'Access, "A gap is recorded");
      Register_Routine
        (T, A_Lesson_Before_And_After_A_Nap'Access,
         "Ask finds a lesson before and after a nap");
      Register_Routine
        (T, What_A_Lesson_Holds'Access,
         "A lesson has its cues, its source and its project");
      Register_Routine
        (T, What_Learn_Refuses'Access, "What learn refuses");
      Register_Routine
        (T, Corrects_Takes_The_Old_One_Out'Access,
         "Corrects takes the old one out");
      Register_Routine (T, Pin_And_Unpin'Access, "Pin and unpin");
      Register_Routine
        (T, List_In_Its_Order'Access, "List in its order, as text and JSON");
      Register_Routine
        (T, A_Broken_Base'Access,
         "With a broken base only the vault is searched");
      Register_Routine
        (T, A_Nap_Needs_The_Vault'Access, "A nap needs the vault");
      Register_Routine
        (T, Sleep_Needs_Its_Switch'Access, "Sleep runs only when it is on");
      Register_Routine
        (T, Sleep_Only_Reads_The_Vault'Access,
         "Sleep only reads the vault");
      Register_Routine
        (T, Reports_Of_Sleep_Runs'Access,
         "Report prints the last day or the named one");
   end Register_Tests;

end Synapse.Commands.Brain.Tests;
