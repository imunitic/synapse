with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Projects;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Record_File;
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
   use type Synapse.Brain.Entries.Entry_Kind;
   use type Synapse.Brain.Experiences.Experience_Kind;
   use type Synapse.Brain.Situation;
   use type Synapse.Brain.Severity;
   use type Lists.Vector;

   package Process_Runner renames Synapse.Ports.Process_Runner;
   package Entries renames Synapse.Brain.Entries;
   package Store renames Synapse.Brain.Store;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   type Lists_Of_Args is array (Positive range <>) of Lists.Vector;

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

   --  Remembers Text with the options of List and returns its id.
   function Remember
     (F : aliased in out Fixture; Text : String; List : Lists.Vector)
      return String is
   begin
      Do_It (F, List, Input => Text & LF);
      declare
         Id : constant String := F.Console.Out_Text;
      begin
         Assert
           (Id'Length = 11 and then Id (Id'First .. Id'First + 1) = "e-",
            "an id: " & Id);
         return Id (Id'First .. Id'Last - 1);
      end;
   end Remember;

   --  The options for a matter, and for a stand, of the session s1.
   function On (Matter : String) return Lists.Vector is
     (Args ("remember", "--matter", Matter, "--session", "claude:s1"));
   function A_Stand return Lists.Vector is
     (Args ("remember", "--stand", "--session", "claude:s1"));

   function With_More
     (List : Lists.Vector; A1 : String; A2 : String := "")
      return Lists.Vector
   is
      Result : Lists.Vector := List;
   begin
      Result.Append (+A1);
      if A2 /= "" then
         Result.Append (+A2);
      end if;
      return Result;
   end With_More;

   procedure Help_And_Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Do_It (F, Args ("--help"));
      Assert (Has (F.Console.Err_Text, "usage: synapse brain ask"), "usage");
      Assert
        (not Has (F.Console.Err_Text, LF & "["),
         "every continued line of the usage is indented");
      Do_It (F, Args ("learn", "--help"));
      Assert (Run (Env (F), Lists.Vectors.Empty_Vector) = 2, "no form");
      Do_It (F, Args ("dream"), 2);
      Do_It (F, Args ("ask"), 2);
      Do_It (F, Args ("ask", " "), 2);
      Do_It (F, Args ("ask", "two", "texts"), 2);
      Do_It (F, Args ("pin"), 2);
      Do_It (F, Args ("unpin", "f-1", "f-2"), 2);
      Do_It (F, Args ("pin", "--severity", "ask"), 2);
      Do_It (F, Args ("pin", "--severity", "error", "f-1"), 2);
      Do_It (F, Args ("unpin", "--severity", "ask", "f-1"), 2);
      Do_It (F, Args ("nap", "--now"), 2);
      Do_It (F, Args ("sleep", "--harness"), 2);
      Do_It (F, Args ("sleep", "--harness", "vim"), 2);
      Do_It (F, Args ("stand"), 2);
      Do_It (F, Args ("stand", "--session"), 2);
      Do_It (F, Args ("stand", "--session", "vim:s1"), 2);
      Do_It (F, Args ("stand", "--session", "claude:"), 2);
      Do_It (F, Args ("stand", "--harness", "claude:s1"), 2);
      Do_It (F, Args ("stand", "--session", "claude:s1", "--now"), 2);
      Do_It (F, Args ("list", "--format", "yaml"), 2);
      Do_It (F, Args ("list", "--topic"), 2);
      Do_It (F, With_More (A_Stand, "--new-topic"), 2);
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
      Do_It (F, Args ("forget"), 2);
      Do_It (F, Args ("unmark", "e-1", "e-2"), 2);
      Do_It (F, Args ("remember", "--session", "claude:s1"), 2);
      Do_It (F, Args ("remember", "--matter", "hook"), 2);
      Do_It (F, Args ("remember", "--stand"), 2);
      Do_It
        (F, Args ("remember", "--matter", "hook", "--session", "vim:s1"), 2);
      Do_It (F, With_More (A_Stand, "--matter", "hook"), 2);
      Do_It (F, With_More (A_Stand, "--cue", "hook"), 2);
      Do_It (F, With_More (A_Stand, "--open"), 2);
      Do_It (F, With_More (On ("hook"), "--open", "--small"), 2);
      Do_It (F, With_More (On ("hook"), "--replaces", "e-1"), 2);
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
                      +"sleep", +"stand", +"remember", +"forget",
                      +"unmark"]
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

   procedure Ask_Says_How_Sure_It_Is (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Known : Synapse.Brain.Fragments.Fragment;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Set_Up (F, Dir);
      Known.Id := +"f-0000000a";
      Known.Text := +"Hurl prints the token.";
      Known.Version := +"hurl 6.1";
      Known.Source := +"designs/wd/Gradle cache.md";
      Items.Append
        (Entries.Item'
           (Kind => Entries.Fragment_Made, Made => Known, others => <>));
      Assert (Store.Add (Root (F), Items), "a fragment with a version");
      Do_It (F, Args ("ask", "hurl 6.1.2 token"));
      Assert
        (Has (F.Console.Out_Text, "brain f-0000000a Hurl prints"),
         "its version: " & F.Console.Out_Text);
      Do_It (F, Args ("ask", "hurl 7.0 token"));
      Assert
        (Has
           (F.Console.Out_Text,
            "brain f-0000000a Check first (it holds for version 6.1, not "
            & "7.0): Hurl prints"),
         "another one: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Ask_Says_How_Sure_It_Is;

   procedure A_Gap_Is_Recorded (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("ask", "xylophone"));
      Assert
        (F.Console.Out_Text =
         "nothing found in the brain or the vault. Nothing is known about "
         & "this here: look it up, and do not answer from memory" & LF,
         "says so: " & F.Console.Out_Text);
      Assert
        (Base_Of (F).Gaps.First_Element = "xylophone", "the gap is kept");
      Do_It (F, Args ("list"));
      Assert (Has (F.Console.Out_Text, "  xylophone" & LF), "and listed");

      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
      Do_It (F, Args ("ask", "marimba"));
      Assert (Has (F.Console.Err_Text, "no vault"), "without a vault");
      Assert
        (F.Console.Out_Text =
         "nothing found in the brain. The vault could not be searched, so "
         & "it may still be known there" & LF,
         "only the brain: " & F.Console.Out_Text);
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
           "brain " & Id & " Check first (learned once): " &
           "Look in the threads" & LF &
           "  vault too. [episode claude:s1]" & LF;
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
             (F, "Read first.", "git push", "--state", "before-irreversible");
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
            and then Made.Triggers (1).State
                     = Synapse.Brain.Before_Irreversible
            and then Made.Triggers (2).Any,
            "the state of each");
         Assert
           (Made.Topic =
            Synapse.Adapters.Projects.Project_At (F.Vars, "."),
            "the topic of the checkout");
         Assert (B.Fragments (Wide).Topic = "", "general");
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
            and then Made.Title = "Gradle cache" and then Made.Topic = "wd",
            "source, title and topic of the note");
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
           (B.Fragments (Right).Topic = "", "the new one is general too");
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
            Do_It (F, Args ("pin", "--severity", "warn", Id));
            Assert (Record_Text (F) = Before, "a second pin writes nothing");
         end;
         Assert (Base_Of (F).Pins (Id) = Synapse.Brain.Warn, "it warns");
         Do_It (F, Args ("pin", "--severity", "ask", Id));
         Assert (Base_Of (F).Pins (Id) = Synapse.Brain.Ask, "now it asks");
         Do_It (F, Args ("pin", Id));
         Assert (Base_Of (F).Pins (Id) = Synapse.Brain.Warn, "and warns");
         Do_It (F, Args ("list"));
         Assert (Has (F.Console.Out_Text, ", warn: Read first."), "listed");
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
         Do_It (F, Args ("pin", "--severity", "ask", Pinned));
         Items.Append
           (Entries.Item'
              (Kind       => Entries.Fired,
               Episode    => +"s2",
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
               and then Place (Text, Pinned) < Place (Text, "fragments:")
               and then Place (Text, "fragments:") < Place (Text, Second)
               and then Place (Text, Second) < Place (Text, First)
               and then
                 Place (Text, First) < Place (Text, "contradictions:"),
               "pinned, the newest first, contradictions: " & Text);
            Assert (Has (Text, Pinned & ", ask: Three."), "how: " & Text);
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
            Assert
              (Ada.Strings.Fixed.Count (Text, """severity"":") = 1
               and then
                 Place (Text, """severity"":""ask""")
                 < Place (Text, """fragments"":"),
               "only a pinned one has a severity: " & Text);
            Assert (Has (Text, """terms"":[""alpha""]"), "terms");
            Assert (Has (Text, """fired"":1,""helped"":0"), "counts");
            Assert
              (Has
                 (Text,
                  """contradictions"":[{""target"":""" & First & """"),
               "contradictions");
         end;

         Do_It (F, Args ("list", "--topic", "wd"));
         Assert
           (F.Console.Out_Text = "the brain is empty" & LF,
            "nothing of another topic: " & F.Console.Out_Text);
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
         Do_It (F, Args ("ask", "xylophone"));
         Assert
           (F.Console.Out_Text =
            "nothing found in the vault. The brain could not be read, so it "
            & "may still be known there" & LF,
            "nothing in the vault: " & F.Console.Out_Text);
         F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
         Do_It (F, Args ("ask", "xylophone"));
         Assert
           (F.Console.Out_Text =
            "neither the brain nor the vault could be searched, so nothing "
            & "can be said about what is known" & LF,
            "neither of them: " & F.Console.Out_Text);
         F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "vault"));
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

   procedure Remember_And_Ask (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id    : constant String :=
           Remember
             (F, "It gets a second," & LF & "so the nap starts later.",
              With_More (On ("Session hook"), "--cue", "xylophone nap"));
         E     : constant Synapse.Brain.Experiences.Experience :=
           Base_Of (F).Experiences (Id);
         Line  : constant String :=
           "memory " & Id & " Check first (a memory of 2026-01-05): "
           & "Session hook: It gets a second," & LF
           & "  so the nap starts later. [episode claude:s1]" & LF;
      begin
         Assert
           (E.Kind = Synapse.Brain.Experiences.Happened
            and then E.What.Title = "Session hook"
            and then E.What.Topic =
              Synapse.Adapters.Projects.Project_At (F.Vars, ".")
            and then E.Made = "2026-01-05T10:00:00Z",
            "its kind, matter, topic and time");
         Assert
           (Natural (E.What.Triggers.Length) = 2
            and then
              E.What.Triggers (1).Terms = Lists.Vector'[+"session", +"hook"]
            and then
              E.What.Triggers (2).Terms = Lists.Vector'[+"xylophone", +"nap"],
            "the matter first, then the cue");

         Do_It (F, Args ("ask", "xylophone"));
         Assert (F.Console.Out_Text = Line, "only it: " & F.Console.Out_Text);
         Assert (Base_Of (F).Gaps.Is_Empty, "that is no gap");

         declare
            Fact : constant String := Learn (F, "Warm it.", "gradle");
            Late : constant String :=
              Remember
                (F, "Waits for a release.",
                 With_More (On ("gradle"), "--closed"));
            Kept : constant String :=
              Remember (F, "Gradle comes next.", A_Stand);
         begin
            Do_It (F, Args ("ask", "gradle"));
            declare
               Text : constant String := F.Console.Out_Text;
            begin
               Assert
                 (Place (Text, "brain " & Fact) = 1
                  and then Place (Text, "vault wd-007") > 0
                  and then
                    Place (Text, "vault wd-007")
                    < Place (Text, "memory " & Late),
                  "after the facts and the notes: " & Text);
               Assert
                 (Has
                    (Text,
                     "memory " & Kept & " Check first (where "
                     & (if E.What.Topic = "" then "things"
                        else To_String (E.What.Topic))
                     & " stood on 2026-01-05): Gradle comes next."),
                  "the stand: " & Text);
            end;
            for Matter of
              Lists.Vector'[+"gradle one", +"gradle two", +"gradle three"]
            loop
               Do_It (F, On (To_String (Matter)), Input => "Text.");
            end loop;
            Do_It (F, Args ("ask", "gradle"));
            Assert
              (Ada.Strings.Fixed.Count (F.Console.Out_Text, "memory e-") = 3,
               "three at most: " & F.Console.Out_Text);
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Remember_And_Ask;

   procedure What_Remember_Refuses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (List : Lists.Vector; Input, Why : String) is
      begin
         Do_It (F, List, 1, Input);
         Assert
           (Has (F.Console.Err_Text, Why)
            and then F.Console.Out_Text = "",
            Why & ": " & F.Console.Err_Text);
      end Refused;

      Many : Lists.Vector := On ("hook");
   begin
      Set_Up (F, Dir);
      Refused (On ("hook"), " " & LF, "cannot be kept: it is empty");
      Refused (On ("hook"), "password=hunter2", "a secret");
      Refused (On ("hook"), [1 .. 601 => 'x'], "cannot be kept");
      Refused (On ("about which"), "Text.", "the matter ""about which"" has");
      Refused (On ("token=abcdef"), "Text.", "a matter cannot be used");
      Refused
        (With_More (On ("hook"), "--cue", "about which"), "Text.",
         "the cue ""about which"" has only common words");
      for Cue of Lists.Vector'[+"c1", +"c2", +"c3", +"c4", +"c5", +"c6"] loop
         Many := With_More (Many, "--cue", To_String (Cue));
      end loop;
      Refused (Many, "Text.", "at most 6 triggers, its matter and 5 cues");
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");

      for Matter of
        Lists.Vector'[+"alpha", +"beta", +"gamma", +"delta", +"epsilon"]
      loop
         Do_It (F, On (To_String (Matter)), Input => "Text.");
      end loop;
      Refused (On ("zeta"), "Text.", "epsilon");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Remember_Refuses;

   procedure A_Stand_Is_Replaced_By_Its_Id (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Old : constant String :=
           Remember (F, "The lookup is done." & [1 .. 1_100 => 'x'], A_Stand);
      begin
         Do_It (F, A_Stand, 1, "Something else.");
         Assert
           (Has (F.Console.Err_Text, Old)
            and then Has (F.Console.Err_Text, "The lookup is done."),
            "without an id it prints the one there: " & F.Console.Err_Text);
         Do_It
           (F, With_More (A_Stand, "--replaces", "e-00000000"), 1, "Else.");
         Assert
           (Has (F.Console.Err_Text, "The lookup is done."),
            "with a wrong one too: " & F.Console.Err_Text);
         declare
            Now : constant String :=
              Remember
                (F, "The commands come next.",
                 With_More (A_Stand, "--replaces", Old));
         begin
            Assert
              (Now /= Old
               and then Natural (Base_Of (F).Experiences.Length) = 1
               and then Base_Of (F).Experiences.Contains (Now),
               "replaced");
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Stand_Is_Replaced_By_Its_Id;

   --  List with the topic named.
   function About (List : Lists.Vector; Topic : String) return Lists.Vector is
     (With_More (List, "--topic", Topic));

   function A_Lesson return Lists.Vector is
     (Args ("learn", "--cue", "gadget off", "--session", "claude:s1"));

   procedure Another_Topic (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F   : aliased Fixture;
      Dir : constant Scratch := Make;

      procedure Refused (List : Lists.Vector; Why : String) is
      begin
         Do_It (F, List, 1, "Lost.");
         Assert (Has (F.Console.Err_Text, Why), "got " & F.Console.Err_Text);
      end Refused;
   begin
      Set_Up (F, Dir);
      Synapse.Test_Vault.Put_Config
        (Dir, "synapse-projects.conf", "gadget=gd" & LF);
      declare
         Stand  : constant String :=
           Remember (F, "The gadget waits for a review.",
                     About (A_Stand, "gd"));
         Lesson : constant String :=
           Learn (F, "Turn the gadget off first.", "gadget off",
                  "--topic", "Gadget");
         Trip   : constant String :=
           Remember (F, "The flight is booked.",
                     About (A_Stand, "Holiday in Solin"));
         B      : constant Synapse.Brain.Base.Base := Base_Of (F);
      begin
         Assert (B.Experiences (Stand).What.Topic = "gd", "a prefix");
         Assert (B.Fragments (Lesson).Topic = "gd", "a project in full");
         Assert
           (B.Experiences (Trip).What.Topic = "Holiday in Solin",
            "a name nobody used before");
      end;
      for List of Lists_Of_Args'[A_Stand, A_Lesson] loop
         Refused
           (About (List, "holiday in Slin"),
            "there is no topic holiday in Slin, but there is Holiday in Solin"
            & "; --new-topic");
         Refused (About (List, "gadgets"), "but there is gd");
         Refused (About (List, "with"), "only common words");
         Refused (About (List, [1 .. 61 => 'x']), "at most 60 bytes");
         Refused (About (List, "two" & LF & "lines"), "one line");
      end loop;
      Refused
        (About (A_Stand, "HOLIDAY in solin"), "The flight is booked.");
      Do_It
        (F, With_More (About (A_Lesson, "Holiday in Slin"), "--new-topic"),
         0, "It rains there.");
      Do_It
        (F, With_More (About (A_Lesson, "gd"), "--general"), 2, "Both.");
      Do_It (F, With_More (A_Lesson, "--new-topic"), 2, "No name.");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Another_Topic;

   procedure A_Stand_Restarts_The_Count (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      Count : constant String :=
        Path (Dir, "home/.claude/state/synapse-stop-nudge-stand-s1");

      procedure Leaves (List : Lists.Vector; Input, Expected : String) is
         Id : constant String := Remember (F, Input, List);
         Is_Now : constant String :=
           Synapse.Adapters.File_Bytes.Read (Count, 64);
      begin
         Assert
           (Is_Now = Expected & LF, Id & " leaves the count at " & Is_Now);
      end Leaves;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Ada.Directories.Create_Path (Path (Dir, "home/.claude/state"));
      declare
         Id : constant String := Remember (F, "The lookup is done.", A_Stand);
      begin
         Assert
           (not Ada.Directories.Exists (Count),
            "a count that has not begun is not made");
         Synapse.Adapters.File_Bytes.Write (Count, "4" & LF);
         Leaves (On ("hook"), "It waits.", "4");
         Leaves
           (About (A_Stand, "Holiday in Solin"), "The flight is booked.",
            "4");
         Do_It (F, A_Stand, 1, "Refused without the id.");
         Assert
           (Synapse.Adapters.File_Bytes.Read (Count, 64) = "4" & LF,
            "a refused stand leaves the count");
         Leaves
           (With_More (A_Stand, "--replaces", Id), "The commands come next.",
            "0");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Stand_Restarts_The_Count;

   procedure Corrects_With_The_Same_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      Dir   : constant Scratch := Make;
      Text  : constant String := "Turn it off first.";
      First : Unbounded_String;

      --  The cues of the only fragment, each in brackets.
      function Cues return String is
         B      : constant Synapse.Brain.Base.Base := Base_Of (F);
         Result : Unbounded_String;
      begin
         for T of B.Fragments (To_String (First)).Triggers loop
            Append (Result, "[");
            for Word of T.Terms loop
               Append (Result, Word & " ");
            end loop;
            Append (Result, "]");
         end loop;
         return To_String (Result);
      end Cues;

      function With_Cues (A, B : String) return Lists.Vector is
        (Args ("learn", "--cue", A, "--cue", B, "--session", "claude:s1"));
   begin
      Set_Up (F, Dir);
      Do_It (F, With_Cues ("gadget off", "gadget"), 0, Text);
      First := +F.Console.Out_Text (1 .. 10);

      Do_It
        (F,
         With_More
           (With_Cues ("gadget off", "switch"), "--corrects",
            To_String (First)),
         0, Text);
      Assert
        (F.Console.Out_Text (1 .. 10) = To_String (First),
         "it is the same fragment");
      Assert
        (Has (Cues, "off") and then Has (Cues, "switch")
         and then not Has (Cues, "[gadget ]"),
         "its cues are the new ones: " & Cues);

      Do_It (F, A_Lesson, 0, Text);
      Assert
        (Has (Cues, "switch"),
         "without a correction the cues are added: " & Cues);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Corrects_With_The_Same_Text;

   procedure Private_And_Twice (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F   : aliased Fixture;
      Dir : constant Scratch := Make;

      function Learned (Text : String; List : Lists.Vector) return String is
      begin
         Do_It (F, List, 0, Text);
         return F.Console.Out_Text;
      end Learned;

      --  Without the line feed after it.
      function Id_Of (Output : String) return String is
        (Output (Output'First .. Output'First + 9));

      function Kept (Id : Unbounded_String)
         return Synapse.Brain.Fragments.Fragment
      is
         B : constant Synapse.Brain.Base.Base := Base_Of (F);
      begin
         return B.Fragments (To_String (Id));
      end Kept;

      Text  : constant String := "Turn it off first.";
      One   : Unbounded_String;
      Two   : Unbounded_String;
      Mine  : Unbounded_String;
      Other : Unbounded_String;
   begin
      Set_Up (F, Dir);
      One := +Id_Of (Learned (Text, About (A_Lesson, "alpha")));
      Assert
        (Kept (One).Topic = "alpha",
         "about one topic");
      Two := +Id_Of (Learned (Text, About (A_Lesson, "bravo")));
      Assert (One = Two, "the same lesson is one fragment");
      Assert
        (Kept (One).Topic = "", "and then about none");

      Mine :=
        +Id_Of
           (Learned
              (Text, With_More (About (A_Lesson, "alpha"), "--private")));
      Assert (Mine /= One, "a private one is another fragment");
      Assert
        (Kept (Mine).Is_Private, "private");
      Other :=
        +Id_Of
           (Learned
              ("Better.", With_More (A_Lesson, "--corrects",
                                     To_String (Mine))));
      Assert
        (Kept (Other).Is_Private
         and then Kept (Other).Topic = "alpha",
         "what corrects it is private too");
      Do_It (F, Args ("list", "--topic", "alpha"));
      Assert
        (Has
           (F.Console.Out_Text,
            To_String (Other) & ", about alpha, private"),
         "list says so: " & F.Console.Out_Text);
      Other :=
        +Id_Of
           (Learned
              ("Best.",
               With_More
                 (With_More (A_Lesson, "--corrects", To_String (Other)),
                  "--general")));
      Assert
        (not Kept (Other).Is_Private,
         "until it is made general");
      Do_It
        (F, With_More (With_More (A_Lesson, "--general"), "--private"), 2,
         "Both.");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Private_And_Twice;

   procedure Forget_And_Unmark (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      Why : Unbounded_String;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("forget", "e-00000000"), 1);
      Assert
        (Has (F.Console.Err_Text, "no experience e-00000000"), "no brain");
      declare
         Id : constant String := Remember (F, "It waits.", On ("hook"));
      begin
         Store.Mark (Root (F), Id, "2026-01-05T10:00:00Z", Why);
         Assert (Why = "", "a candidate");
         Do_It (F, Args ("unmark", "e-00000000"), 1);
         Assert (Has (F.Console.Err_Text, "no experience"), "unknown");
         Do_It (F, Args ("unmark", Id));
         Assert (Base_Of (F).Experiences (Id).Marked = "", "no candidate");

         F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
         for List of
           Lists_Of_Args'[Args ("unmark", Id), On ("other"), A_Stand]
         loop
            Do_It (F, List, 1, "Text.");
            Assert
              (F.Console.Err_Text =
               "synapse brain: switched off (SYNAPSE_BRAIN_EXPERIENCE)" & LF,
               "off: " & F.Console.Err_Text);
         end loop;
         Do_It (F, Args ("ask", "hook"));
         Assert
           (not Has (F.Console.Out_Text, "memory " & Id), "nothing comes up");
         Do_It (F, Args ("forget", Id));
         F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
         Assert
           (Base_Of (F).Experiences.Is_Empty, "deleted also when it is off");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Forget_And_Unmark;

   procedure Forget_A_Fragment (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      --  The last entry of the record.
      function Last_Entry return Entries.Item is
         Text  : constant String := Record_Text (F);
         Lines : constant String := Text (Text'First .. Text'Last - 1);
         Break : constant Natural :=
           Ada.Strings.Fixed.Index (Lines, "" & LF, Ada.Strings.Backward);
      begin
         return
           Entries.From_Line
             ((if Break = 0 then Lines
               else Lines (Break + 1 .. Lines'Last))).Value;
      end Last_Entry;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("forget", "f-00000001"), 1);
      Assert
        (Has (F.Console.Err_Text, "there is no fragment f-00000001"),
         "no brain: " & F.Console.Err_Text);
      declare
         Id    : constant String :=
           Learn (F, "Read first.", "push", "--topic", "alpha");
         Items : Entries.Entry_Vectors.Vector;
         Noted : Synapse.Brain.Fragments.Fragment;
      begin
         Do_It (F, Args ("forget", "f-00000001"), 1);
         Assert
           (Has (F.Console.Err_Text, "there is no fragment f-00000001"),
            "unknown: " & F.Console.Err_Text);

         Do_It (F, Args ("pin", Id));
         declare
            Before : constant String := Record_Text (F);
         begin
            Do_It (F, Args ("forget", Id), 1);
            Assert
              (F.Console.Err_Text =
               "synapse brain: " & Id & " is pinned; take the pin away first "
               & "with ""synapse brain unpin " & Id & """" & LF,
               "pinned: " & F.Console.Err_Text);
            Assert (Record_Text (F) = Before, "and nothing is written");
         end;
         Assert (Base_Of (F).Fragments.Contains (Id), "it stays");

         Do_It (F, Args ("unpin", Id));
         Do_It (F, Args ("forget", Id));
         Assert (not Base_Of (F).Fragments.Contains (Id), "it is gone");
         declare
            E : constant Entries.Item := Last_Entry;
         begin
            Assert
              (E.Kind = Entries.Forgotten
               and then E.Target = Id
               and then E.Topic = "alpha"
               and then E.At_Time = "2026-01-05T10:00:00Z"
               and then E.Other = "",
               "with its topic, and no note: " & Record_Text (F));
         end;

         Noted.Id     := +"f-0000000a";
         Noted.Text   := +"The daemon keeps it warm.";
         Noted.Topic  := +"wd";
         Noted.Source := +"designs/wd/Gradle cache.md";
         Items.Append
           (Entries.Item'
              (Kind => Entries.Fragment_Made, Made => Noted, others => <>));
         Assert (Store.Add (Root (F), Items), "a fragment of a note");
         Do_It (F, Args ("forget", "f-0000000a"));
         Assert
           (Last_Entry.Other = "designs/wd/Gradle cache.md",
            "with its note: " & Record_Text (F));

         Synapse.Adapters.File_Bytes.Write
           (Store.Base_Path (Root (F)), "broken");
         Do_It (F, Args ("forget", Id), 1);
         Assert
           (Has (F.Console.Err_Text, "the brain cannot be read"),
            "unreadable: " & F.Console.Err_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Forget_A_Fragment;

   procedure A_Lesson_From_An_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id     : constant String := Remember (F, "A second.", On ("hook"));
         Other  : constant String := Remember (F, "Two.", On ("nap"));
         Before : constant String := Record_Text (F);
      begin
         Do_It
           (F,
            Args
              ("learn", "--cue", "hook", "--session", "claude:s1", "--from",
               "e-00000000"),
            1, "A hook gets a second.");
         Assert
           (Has (F.Console.Err_Text, "no experience e-00000000")
            and then Record_Text (F) = Before,
            "nothing is written without it");
         declare
            Fact : constant String :=
              Learn (F, "A hook gets a second.", "hook", "--from", Id);
            B    : constant Synapse.Brain.Base.Base := Base_Of (F);
         begin
            Assert (B.Fragments.Contains (Fact), "the lesson");
            Assert
              (not B.Experiences.Contains (Id)
               and then B.Experiences.Contains (Other),
               "takes the place of the experience");
         end;
         F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
         Assert
           (Learn (F, "Naps take two.", "nap", "--from", Other) /= "",
            "also when it is off");
         F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
         Assert (Base_Of (F).Experiences.Is_Empty, "deleted too");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Lesson_From_An_Experience;

   procedure List_The_Experiences (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      Why : Unbounded_String;

      Fired : Entries.Item (Entries.Fired);
   begin
      Set_Up (F, Dir);
      declare
         Here  : constant String :=
           Synapse.Adapters.Projects.Project_At (F.Vars, ".");
         Of_It : constant String :=
           (if Here = "" then "" else ", about " & Here);
         Stand : constant String := Remember (F, "Half done.", A_Stand);
         First : constant String := Remember (F, "A second.", On ("hook"));
      begin
         F.Clock.Now := +"2026-01-06T10:00:00Z";
         declare
            Second : constant String :=
              Remember
                (F, "Sunny.", With_More (On ("weather"), "--small"));
         begin
            Store.Mark (Root (F), First, "2026-01-06T10:00:00Z", Why);
            Assert (Why = "", "a candidate");
            Fired.At_Time := +"2026-01-06T10:00:00Z";
            Fired.Origin  := +"claude";
            Fired.Episode := +"s2";
            Fired.Target  := +First;
            Fired.Trigger_Id :=
              Base_Of (F).Experiences (First).What.Triggers.First_Element.Id;
            Assert
              (Store.Add
                 (Root (F), Entries.Entry_Vectors.To_Vector (Fired, 1)),
               "it came up");
            Do_It (F, Args ("list"));
            declare
               Text : constant String := F.Console.Out_Text;
            begin
               Assert
                 (Place (Text, "experience:" & LF & "  " & Stand) = 1
                  and then Place (Text, Stand) < Place (Text, Second)
                  and then Place (Text, Second) < Place (Text, First),
                  "the stand, then the last changed: " & Text);
               Assert
                 (Has
                    (Text,
                     Stand & " 2026-01-05 stand" & Of_It
                     & ": Half done. [episode claude:s1]" & LF),
                  "a stand: " & Text);
               Assert
                 (Has
                    (Text,
                     First & " 2026-01-05 happened" & Of_It
                     & ", may be a fact: hook: A second."),
                  "a candidate: " & Text);
               Assert
                 (Has (Text, " hook" & LF) and then not Has (Text, "fired"),
                  "a trigger without counts, also after it fired: " & Text);
            end;
            Do_It (F, Args ("list", "--format", "json"));
            declare
               Text : constant String := F.Console.Out_Text;
            begin
               Assert (Synapse.Core.JSON.Parse (Text).Ok, "JSON: " & Text);
               Assert
                 (Has (Text, """format"":""synapse-brain/v1"""), "format");
               Assert
                 (Has
                    (Text,
                     """experiences"":[{""id"":""" & Stand
                     & """,""kind"":""stand"",""matter"":"""""),
                  "the stand first: " & Text);
               Assert
                 (Has
                    (Text,
                     """made"":""2026-01-05T10:00:00Z"",""changed"":"
                     & """2026-01-05T10:00:00Z"",""days"":[""2026-01-05""],"
                     & """candidate"":true,""triggers"":[{"),
                  "a candidate: " & Text);
               Assert
                 (Ada.Strings.Fixed.Count
                    (Text, """fired"":1,""helped"":0") = 1,
                  "the counts of the cue that woke it: " & Text);
            end;
         end;
         Do_It (F, Args ("list", "--topic", "elsewhere"));
         Assert
           (F.Console.Out_Text = "the brain is empty" & LF,
            "none of another topic: " & F.Console.Out_Text);
         Do_It (F, Args ("list", "--topic", Here));
         Assert (Has (F.Console.Out_Text, Stand), "those of this one");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_The_Experiences;

   --  The object about Id in Text, the JSON of `list`.
   function Object_Of (Text, Id : String) return String is
      First : constant Natural := Place (Text, "{""id"":""" & Id & """,");
      Depth : Natural := 0;
   begin
      Assert (First > 0, Id & " is listed: " & Text);
      for I in First .. Text'Last loop
         if Text (I) = '{' then
            Depth := Depth + 1;
         elsif Text (I) = '}' then
            Depth := Depth - 1;
            if Depth = 0 then
               return Text (First .. I);
            end if;
         end if;
      end loop;
      return "";
   end Object_Of;

   procedure List_The_Stories (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         First  : constant String := Learn (F, "One.", "alpha", "--general");
         Second : constant String := Learn (F, "Two.", "beta", "--general");
         Pinned : constant String := Learn (F, "Three.", "gamma", "--general");
         Memory : constant String := Remember (F, "A second.", On ("hook"));
         B      : constant Synapse.Brain.Base.Base := Base_Of (F);
         Items  : Entries.Entry_Vectors.Vector;

         --  Id came up by its first cue, and was used a minute later.
         procedure Wake_And_Use (Id : String; Trigger_Id : Unbounded_String)
         is
         begin
            Items.Append
              (Entries.Item'
                 (Kind       => Entries.Fired,
                  At_Time    => +"2026-01-06T08:59:00Z",
                  Episode    => +"s2",
                  Target     => +Id,
                  Trigger_Id => Trigger_Id,
                  others     => <>));
            Items.Append
              (Entries.Item'
                 (Kind    => Entries.Used,
                  At_Time => +"2026-01-06T09:00:00Z",
                  Episode => +"s2",
                  Target  => +Id,
                  others  => <>));
         end Wake_And_Use;

         function Woken (Cue : String) return String is
           ("""uses"":1,""last_used"":""2026-01-06T09:00:00Z"","
            & """last_woken"":{""at"":""2026-01-06T08:59:00Z"",""cue"":"""
            & Cue & """},");

         Never : constant String :=
           """uses"":0,""last_used"":"""",""last_woken"":null,";
         Counts : constant String := """fired"":1,""helped"":1";
      begin
         Do_It (F, Args ("pin", Pinned));
         Do_It (F, Args ("list", "--format", "json"));
         Assert
           (Has
              (Object_Of (F.Console.Out_Text, Memory),
               """fired"":0,""helped"":0}")
            and then Has (Object_Of (F.Console.Out_Text, Memory), Never),
            "an experience to which nothing happened: "
            & F.Console.Out_Text);

         Wake_And_Use (First, B.Fragments (First).Triggers (1).Id);
         Wake_And_Use
           (Memory, B.Experiences (Memory).What.Triggers.First_Element.Id);
         Items.Append
           (Entries.Item'
              (Kind   => Entries.Linked,
               Target => +First,
               Other  => +Second,
               others => <>));
         Assert (Store.Add (Root (F), Items), "used, and linked");

         Do_It (F, Args ("list", "--format", "json"));
         declare
            Text  : constant String := F.Console.Out_Text;
            One   : constant String := Object_Of (Text, First);
            Two   : constant String := Object_Of (Text, Second);
            Three : constant String := Object_Of (Text, Pinned);
            Past  : constant String := Object_Of (Text, Memory);
         begin
            Assert (Synapse.Core.JSON.Parse (Text).Ok, "JSON: " & Text);
            Assert
              (Has
                 (One,
                  """made"":""2026-01-05T10:00:00Z"",""links"":["""
                  & Second & """]," & Woken ("alpha")
                  & """certainty"":{""level"":""check_first"",""why"":"""),
               "a fragment: " & One);
            Assert (Has (One, Counts), "its counts: " & One);
            Assert
              (Has (Two, """links"":[""" & First & """]," & Never),
               "the other side of the link: " & Two);
            Assert
              (Has (Three, """links"":[]," & Never)
               and then
                 Has
                   (Three,
                    """certainty"":{""level"":""rule"",""why"":""""}"),
               "a pinned one is a rule: " & Three);
            Assert
              (Has
                 (Past,
                  Woken ("hook")
                  & """certainty"":{""level"":""check_first"","
                  & """why"":""a memory of 2026-01-05""}"),
               "an experience: " & Past);
            Assert (Has (Past, Counts), "its counts: " & Past);
            Assert (not Has (Past, """links"""), "and no links: " & Past);
         end;

         Do_It (F, Args ("list"));
         declare
            Text : constant String := F.Console.Out_Text;
         begin
            Assert
              (Has (Text, " alpha: fired 1, helped 1" & LF)
               and then Has (Text, " hook" & LF)
               and then not Has (Text, "check_first")
               and then not Has (Text, "2026-01-06"),
               "the text says none of it: " & Text);
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_The_Stories;

   --  Answers every question with Answer, one fragment unless a test says
   --  something else, and notes what it was asked and whether the brain was
   --  off for it.
   type Fake_Harness is limited new Process_Runner.Runner with record
      --  Inside a JSON text, so each quote has a backslash.
      Answer  : Unbounded_String :=
        +("{\""fragments\"":[{\""text\"":\""Keep the daemon.\"","
          & "\""cues\"":[[\""daemon\""]]}]}");
      Program : Unbounded_String;
      Asked   : Unbounded_String;
      Brain   : Unbounded_String;

      --  OPENCODE_CONFIG_CONTENT, as the program got it.
      Settings : Unbounded_String;
      Calls    : Natural := 0;
   end record;

   overriding
   function Run
     (R       : in out Fake_Harness;
      Program : String;
      Args    : Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result
   is
      pragma Unreferenced (Args);
   begin
      R.Program := +Program;
      R.Asked := Opts.Stdin;
      R.Brain := +Ada.Environment_Variables.Value ("SYNAPSE_BRAIN", "");
      R.Settings :=
        +Ada.Environment_Variables.Value ("OPENCODE_CONFIG_CONTENT", "");
      R.Calls := R.Calls + 1;
      return
        (Output =>
           +("{""type"":""result"",""result"":"""
             & To_String (R.Answer)
             & """,""usage"":{""input_tokens"":10,""output_tokens"":5}}"),
         others => <>);
   end Run;

   --  What SYNAPSE_BRAIN was in the environment before any test ran.
   Had_Brain   : constant Boolean :=
     Ada.Environment_Variables.Exists ("SYNAPSE_BRAIN");
   Brain_Value : constant String :=
     Ada.Environment_Variables.Value ("SYNAPSE_BRAIN", "");

   --  Undoes what a deep sleep sets, because the next tests start programs
   --  too.
   procedure Restore is
   begin
      if Had_Brain then
         Ada.Environment_Variables.Set ("SYNAPSE_BRAIN", Brain_Value);
      else
         Ada.Environment_Variables.Clear ("SYNAPSE_BRAIN");
      end if;
   end Restore;

   --  The origins of the sleeps in the record, in their order, each with a
   --  blank after it. A light one is "-".
   function Sleeps_Of (F : Fixture) return String is
      Items  : Entries.Entry_Vectors.Vector;
      Next   : Natural;
      Result : Unbounded_String;
   begin
      Synapse.Brain.Record_File.Read_From
        (Store.Record_Path (Root (F)), 0, Items, Next);
      for E of Items loop
         if E.Kind = Entries.Slept then
            Append (Result, (if E.Origin = "" then +"-" else E.Origin));
            Append (Result, " ");
         end if;
      end loop;
      return To_String (Result);
   end Sleeps_Of;

   procedure Sleep_Needs_Its_Switch (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "off");
      for List of Lists_Of_Args'
        [Args ("sleep"), Args ("sleep", "--harness", "claude")]
      loop
         Do_It (F, List, 1);
         Assert
           (F.Console.Err_Text =
            "synapse brain: the sleep run is switched off "
            & "(SYNAPSE_BRAIN_SLEEP)" & LF,
            F.Console.Err_Text);
      end loop;
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "light");
      Do_It (F, Args ("sleep", "--harness", "claude"), 1);
      Assert
        (F.Console.Err_Text =
         "synapse brain: the deep sleep is switched off "
         & "(SYNAPSE_BRAIN_SLEEP is light)" & LF,
         F.Console.Err_Text);
      Do_It (F, Args ("sleep", "claude"), 2);
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Sleep_Needs_Its_Switch;

   procedure The_Light_Sleep_Needs_No_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
      Do_It (F, Args ("sleep"), 1);
      Assert
        (F.Console.Err_Text =
         "synapse brain: the light sleep failed: there is no brain yet" & LF,
         F.Console.Err_Text);
      declare
         First  : constant String :=
           Learn (F, "Run one test with just test-one.", "parser tests");
         Second : constant String :=
           Learn (F, "run one test with just test-one", "suite slow");
      begin
         Assert (First /= Second, "two fragments");
         Do_It (F, Args ("sleep"));
         Assert
           (F.Console.Out_Text = "" and then F.Console.Err_Text = "",
            F.Console.Err_Text);
         Assert
           (Natural (Base_Of (F).Fragments.Length) = 1, "they are one now");
      end;
      Assert (Sleeps_Of (F) = "- ", "a light one: " & Sleeps_Of (F));
      Do_It (F, Args ("report"));
      Assert
        (Has (F.Console.Out_Text, "# Light sleep of 2026-01-05"),
         F.Console.Out_Text);

      Ada.Directories.Create_Path (Store.Sleep_Lock (Root (F)));
      Do_It (F, Args ("sleep"));
      Assert (Has (F.Console.Err_Text, "another sleep"), "a held lock");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Light_Sleep_Needs_No_Vault;

   procedure The_Light_Sleep_Comes_First_Once_A_Day
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      F    : aliased Fixture;

      --  In place of the harness, so that no test asks a real one.
      Runner : aliased Fake_Harness;

      procedure Sleep_Deeply is
         Env  : constant Environment :=
           (Console    => F.Console'Access,
            Vars       => F.Vars'Access,
            Runner     => Runner'Access,
            Clock      => F.Clock'Access,
            Extractors => F.Extractors'Access,
            Argv0      => <>);
         Code : Exit_Code;
      begin
         F.Console.Clear;
         Code := Run (Env, Args ("sleep", "--harness", "claude"));
         Assert
           (Code = 0,
            "code" & Code'Image & ": " & F.Console.Err_Text);
      end Sleep_Deeply;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
      Do_It (F, Args ("sleep", "--harness", "claude"), 1);
      Assert
        (Has (F.Console.Err_Text, "the light sleep failed: ")
         and then Has (F.Console.Err_Text, "the sleep run failed: "),
         "the deep one still runs: " & F.Console.Err_Text);

      Do_It
        (F, Args ("learn", "--cue", "parser", "--general", "--session",
                  "claude:s1"),
         Input => "Run one test." & LF);
      Do_It (F, Args ("sleep"));
      Sleep_Deeply;
      Assert (Runner.Program = "claude", "the harness that was named");
      Assert (Sleeps_Of (F) = "- claude ", "not again: " & Sleeps_Of (F));
      F.Clock.Now := +"2026-01-06T10:00:00Z";
      Sleep_Deeply;
      Assert
        (Sleeps_Of (F) = "- claude - claude ",
         "the next day: " & Sleeps_Of (F));
      Restore;
      Remove (Dir);
   exception
      when others =>
         Restore;
         Remove (Dir);
         raise;
   end The_Light_Sleep_Comes_First_Once_A_Day;

   procedure Sleep_Only_Reads_The_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Note   : constant String := "designs/wd/Gradle cache.md";
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Runner : aliased Fake_Harness;
      Items  : Entries.Entry_Vectors.Vector;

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
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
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
      Do_It (F, Args ("list", "--topic", "wd"));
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

   procedure Only_Opencode_Gets_Its_Settings
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Name  : constant String := "OPENCODE_CONFIG_CONTENT";
      Had   : constant Boolean := Ada.Environment_Variables.Exists (Name);
      Value : constant String := Ada.Environment_Variables.Value (Name, "");

      procedure Put_Back is
      begin
         if Had then
            Ada.Environment_Variables.Set (Name, Value);
         else
            Ada.Environment_Variables.Clear (Name);
         end if;
         Restore;
      end Put_Back;

      procedure Check (Harness, Expected : String) is
         Dir    : constant Scratch := Make;
         F      : aliased Fixture;
         Runner : aliased Fake_Harness;
      begin
         Set_Up (F, Dir);
         F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
         Assert
           (Store.Add
              (Root (F),
               [Entries.Item'
                  (Kind    => Entries.Used,
                   At_Time => +"2099-01-01T00:00:00Z",
                   Target  => +"designs/wd/Gradle cache.md",
                   others  => <>)]),
            "a used note");
         Ada.Environment_Variables.Clear (Name);
         declare
            Env     : constant Environment :=
              (Console    => F.Console'Access,
               Vars       => F.Vars'Access,
               Runner     => Runner'Access,
               Clock      => F.Clock'Access,
               Extractors => F.Extractors'Access,
               Argv0      => <>);
            --  The fake answers as one harness does, so the others fail.
            Ignored : constant Exit_Code :=
              Run (Env, Args ("sleep", "--harness", Harness));
         begin
            Assert
              (Runner.Calls > 0 and then Runner.Settings = Expected,
               Harness & " got: " & To_String (Runner.Settings));
         end;
         Remove (Dir);
      exception
         when others =>
            Remove (Dir);
            raise;
      end Check;
   begin
      Check ("claude", "");
      Check ("codex", "");
      Check ("opencode", "{""permission"":{""*"":""deny""}}");
      Put_Back;
   exception
      when others =>
         Put_Back;
         raise;
   end Only_Opencode_Gets_Its_Settings;

   procedure A_Stand_Run_Needs_Its_Switches (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (Why : String) is
      begin
         Do_It (F, Args ("stand", "--session", "claude:s1"), 1);
         Assert
           (F.Console.Err_Text = "synapse brain: " & Why & LF,
            F.Console.Err_Text);
      end Refused;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "off");
      Refused ("the sleep run is switched off (SYNAPSE_BRAIN_SLEEP)");
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "light");
      Refused
        ("the deep sleep is switched off (SYNAPSE_BRAIN_SLEEP is light)");
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
      F.Vars.Set ("SYNAPSE_BRAIN_STAND_TURNS", "0");
      Refused ("switched off (SYNAPSE_BRAIN_STAND_TURNS is 0)");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Refused ("switched off (SYNAPSE_BRAIN_EXPERIENCE)");
      Assert
        (not Ada.Directories.Exists (Store.Folder (Root (F))),
         "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Stand_Run_Needs_Its_Switches;

   procedure A_Stand_Run_Asks_The_Harness (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Runner : aliased Fake_Harness;

      --  One run for the session Id, which says nothing on standard output.
      procedure Bring_Up_To_Date
        (Id : String; Expected : Exit_Code; Problem : String := "")
      is
         Env  : constant Environment :=
           (Console    => F.Console'Access,
            Vars       => F.Vars'Access,
            Runner     => Runner'Access,
            Clock      => F.Clock'Access,
            Extractors => F.Extractors'Access,
            Argv0      => <>);
         Code : Exit_Code;
      begin
         F.Console.Clear;
         Code := Run (Env, Args ("stand", "--session", "claude:" & Id));
         Assert
           (Code = Expected and then F.Console.Out_Text = ""
            and then F.Console.Err_Text = Problem,
            Id & " gives" & Code'Image & ": " & F.Console.Out_Text
            & F.Console.Err_Text);
      end Bring_Up_To_Date;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
      --  The run needs no vault.
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "gone"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "s1.jsonl"),
         "{""type"":""user"",""isSidechain"":false,"
         & """timestamp"":""2026-01-05T09:10:00.000Z"","
         & """message"":{""role"":""user"",""content"":""Fix the parser""},"
         & """origin"":{""kind"":""human""},""promptSource"":""typed""}"
         & LF);
      Assert
        (Store.Add
           (Root (F),
            [Entries.Item'
               (Kind    => Entries.Episode_Began,
                At_Time => +"2026-01-05T09:00:00Z",
                Origin  => +"claude",
                Episode => +"s1",
                Topic   => +"wd",
                Trace   => +Path (Dir, "s1.jsonl"),
                others  => <>)]),
         "the session");
      Runner.Answer := +"{\""stand\"":\""The parser is being fixed.\""}";

      Bring_Up_To_Date ("s1", 0);
      Assert
        (Runner.Program = "claude" and then Runner.Calls = 1
         and then Has (To_String (Runner.Asked), "Fix the parser"),
         "asked once, with the session:" & Runner.Calls'Image);
      Assert (Runner.Brain = "off", "its session has no brain");
      Do_It (F, Args ("list", "--topic", "wd"));
      Assert
        (Has (F.Console.Out_Text, "The parser is being fixed."),
         "the stand: " & F.Console.Out_Text);

      Bring_Up_To_Date ("s1", 0);
      Assert (Runner.Calls = 1, "nothing new asks nobody");
      Bring_Up_To_Date
        ("s2", 1,
         "synapse brain: the stand is as it was: the session is not known"
         & LF);
      Restore;
      Remove (Dir);
   exception
      when others =>
         Restore;
         Remove (Dir);
         raise;
   end A_Stand_Run_Asks_The_Harness;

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

   --  The options that make an intention on Matter.
   function Open_On (Matter : String) return Lists.Vector is
     (With_More (On (Matter), "--open"));

   --  Makes an intention with the options of List and returns its id.
   function Intend
     (F : aliased in out Fixture; Text : String; List : Lists.Vector)
      return String is
   begin
      Do_It (F, List, Input => Text & LF);
      declare
         Id : constant String := F.Console.Out_Text;
      begin
         Assert
           (Id'Length = 11 and then Id (Id'First .. Id'First + 1) = "i-",
            "an id: " & Id);
         return Id (Id'First .. Id'Last - 1);
      end;
   end Intend;

   function Intentions_Of
     (F : Fixture) return Synapse.Brain.Intentions.Intention_Vectors.Vector
   is
      Items : Synapse.Brain.Intentions.Intention_Vectors.Vector;
      Fine  : Boolean;
   begin
      Store.Read_Intentions (Root (F), Items, Fine);
      Assert (Fine, "the intentions can be read");
      return Items;
   end Intentions_Of;

   --  The entry of Kind in the record that is about Id.
   function Entry_About
     (F : Fixture; Kind : Entries.Entry_Kind; Id : String)
      return Entries.Item
   is
      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      Synapse.Brain.Record_File.Read_From
        (Store.Record_Path (Root (F)), 0, Items, Next);
      for E of Items loop
         if E.Kind = Kind and then E.Target = Id then
            return E;
         end if;
      end loop;
      Assert (False, "no " & Kind'Image & " about " & Id);
      return Items.First_Element;
   end Entry_About;

   procedure An_Intention_Is_Made (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Id : constant String :=
           Intend
             (F, "Check the wrappers.",
              With_More
                (With_More
                   (With_More
                      (With_More (Open_On ("windows wrappers"), "--before",
                                  "gh release"),
                       "--from", "2026-01-06"),
                    "--until", "2028-02-29"),
                 "--cue", "scoop bucket"));
         N  : constant Synapse.Brain.Intentions.Intention :=
           Intentions_Of (F).First_Element;
      begin
         Assert
           (N.What.Id = Id and then N.What.Title = "windows wrappers"
            and then N.What.Text = "Check the wrappers."
            and then N.When_Due.Command = "gh release"
            and then N.When_Due.First_Day = "2026-01-06"
            and then N.When_Due.Last_Day = "2028-02-29"
            and then N.What.Source = "episode claude:s1"
            and then Natural (N.What.Triggers.Length) = 2,
            "what it holds");
         Assert (Base_Of (F).Experiences.Is_Empty, "no experience");
         Assert
           (Entry_About (F, Entries.Intention_Made, Id).Episode = "s1",
            "recorded");
         Assert
           (Intend (F, "Check both.", Open_On ("windows wrappers")) = Id
            and then Natural (Intentions_Of (F).Length) = 1,
            "a later one on the matter replaces it");
      end;

      --  A topic that only an intention has is a known one.
      declare
         Id : constant String :=
           Intend
             (F, "File it.",
              With_More
                (With_More (Open_On ("the forms"), "--topic", "tax return"),
                 "--new-topic"));
      begin
         Do_It
           (F,
            With_More (Open_On ("the fee"), "--topic", "tax returns"),
            1, "Pay it.");
         Assert
           (Has (F.Console.Err_Text, "but there is tax return"),
            F.Console.Err_Text);
         Assert
           (Intend
              (F, "Send it.",
               With_More (Open_On ("the forms"), "--topic", "Tax Return"))
            = Id,
            "in its own spelling");
      end;
      Remove (Dir);
   end An_Intention_Is_Made;

   procedure What_An_Intention_Refuses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (List : Lists.Vector; Why : String) is
      begin
         Do_It (F, List, 1, "Later.");
         Assert (Has (F.Console.Err_Text, Why), F.Console.Err_Text);
      end Refused;
   begin
      Set_Up (F, Dir);
      for Flag of Lists.Vector'[+"--before", +"--from", +"--until"] loop
         Do_It (F, With_More (On ("hook"), To_String (Flag), "2026-01-31"), 2);
         Do_It
           (F,
            With_More
              (With_More (On ("hook"), "--closed"), To_String (Flag),
               "2026-01-31"),
            2);
      end loop;
      for Kind of Lists.Vector'[+"--open", +"--closed", +"--small"] loop
         Do_It
           (F, With_More (On ("hook"), "--dropped", To_String (Kind)), 2);
         Do_It
           (F, With_More (On ("hook"), To_String (Kind), "--dropped"), 2);
      end loop;
      Do_It (F, With_More (A_Stand, "--dropped"), 2);
      Do_It (F, With_More (On ("hook"), "--dropped", "--private"), 2);
      Do_It
        (F,
         With_More
           (With_More (On ("hook"), "--dropped"), "--cue", "session hook"),
         2);

      for Day of
        Lists.Vector'[+"soon", +"2026-1-31", +"2026-13-01", +"2026-02-29",
                      +"2026-04-31", +"2026-01-00", +"2100-02-29"]
      loop
         Refused
           (With_More (Open_On ("hook"), "--from", To_String (Day)),
            "--from takes a day");
         Refused
           (With_More (Open_On ("hook"), "--until", To_String (Day)),
            "--until takes a day");
      end loop;
      Refused
        (With_More
           (With_More (Open_On ("hook"), "--from", "2026-02-02"), "--until",
            "2026-02-01"),
         "it would never be due");
      Refused
        (With_More (Open_On ("hook"), "--until", "2026-01-04"),
         "--until is before today, 2026-01-05");
      Refused
        (With_More (Open_On ("hook"), "--before", "   "),
         "--before takes a command");
      Refused
        (With_More (Open_On ("hook"), "--before", "git" & LF & "push"),
         "--before takes a command");
      Refused (Open_On ("about which"), "the matter ""about which"" has");
      Do_It (F, Open_On ("hook"), 1, "");
      Assert (Intentions_Of (F).Is_Empty, "nothing was made");

      F.Vars.Set ("SYNAPSE_BRAIN_INTENTION_SIZE", "1");
      declare
         Id : constant String := Intend (F, "One.", Open_On ("first matter"));
      begin
         Refused (Open_On ("second matter"), "first matter");
         Refused
           (With_More (Open_On ("first matter"), "--until", "2000-01-01"),
            "--until is before today");
         Refused
           (With_More (Open_On ("second matter"), "--until", "2000-01-01"),
            "--until is before today");
         Assert
           (Natural (Intentions_Of (F).Length) = 1
            and then Intentions_Of (F).First_Element.What.Id = Id
            and then Intentions_Of (F).First_Element.What.Text = "One.",
            "only the first, as it was");
      end;
      Remove (Dir);
   end What_An_Intention_Refuses;

   procedure A_Done_Intention (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE_SESSION", "1");
      declare
         Kept : constant String := Remember (F, "Full.", On ("other work"));
         Id   : constant String :=
           Intend
             (F, "Check it.",
              With_More (Open_On ("windows wrappers"), "--private"));
      begin
         --  Another topic has no such intention, so this is a closed point,
         --  which the session has no room for.
         Do_It
           (F,
            With_More
              (With_More
                 (With_More (On ("windows wrappers"), "--closed"), "--topic",
                  "elsewhere"),
               "--new-topic"),
            1, "Checked.");
         Assert (Natural (Intentions_Of (F).Length) = 1, "still open");

         declare
            Done : constant String :=
              Remember
                (F, "Checked the wrappers.",
                 With_More (On ("Windows, Wrappers"), "--closed"));
            E    : constant Synapse.Brain.Experiences.Experience :=
              Base_Of (F).Experiences (Done);
         begin
            Assert (Intentions_Of (F).Is_Empty, "it is gone");
            Assert
              (E.Kind = Synapse.Brain.Experiences.Closed_Point
               and then E.What.Text = "Checked the wrappers."
               and then E.What.Is_Private,
               "a private closed experience");
            Assert
              (Entry_About (F, Entries.Intention_Done, Id).Other = Done,
               "recorded with the experience");
            Assert (Base_Of (F).Experiences.Contains (Kept), "beside it");
         end;
      end;

      --  A missed one is not open.
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE_SESSION", "5");
      declare
         Late : constant String :=
           Intend
             (F, "Too late.",
              With_More (Open_On ("old matter"), "--until", "2026-01-05"));
      begin
         F.Clock.Now := +"2026-01-06T10:00:00Z";
         Do_It (F, With_More (On ("old matter"), "--dropped"), 1);
         Do_It
           (F, With_More (On ("old matter"), "--closed"), Input => "Did it.");
         Assert
           (Natural (Intentions_Of (F).Length) = 1
            and then Intentions_Of (F).First_Element.What.Id = Late,
            "it stays to be named as missed");
      end;
      Remove (Dir);
   end A_Done_Intention;

   procedure A_Dropped_Intention (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         First  : constant String := Intend (F, "One.", Open_On ("first one"));
         Second : constant String :=
           Intend (F, "Two.", Open_On ("second one"));
      begin
         Do_It
           (F, With_More (On ("first one"), "--dropped"), Input => "Unread.");
         Assert (F.Console.Out_Text = "", F.Console.Out_Text);
         Assert
           (Natural (Intentions_Of (F).Length) = 1
            and then Base_Of (F).Experiences.Is_Empty,
            "it leaves nothing");
         Assert
           (Entry_About (F, Entries.Intention_Dropped, First).Target = First,
            "recorded");
         Do_It (F, With_More (On ("first one"), "--dropped"), 1);
         Assert
           (Has
              (F.Console.Err_Text, "there is no open intention on first one"),
            F.Console.Err_Text);

         Do_It (F, Args ("forget", Second));
         Assert (Intentions_Of (F).Is_Empty, "forgotten");
         Assert
           (Entry_About (F, Entries.Intention_Dropped, Second).Target = Second,
            "as dropped");
         Do_It (F, Args ("forget", Second), 1);
         Assert
           (Has (F.Console.Err_Text, "there is no intention " & Second),
            F.Console.Err_Text);
      end;
      Remove (Dir);
   end A_Dropped_Intention;

   procedure Intentions_Without_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      declare
         Done    : constant String :=
           Intend (F, "One.", Open_On ("first one"));
         Dropped : constant String :=
           Intend (F, "Two.", Open_On ("second one"));
         Gone    : constant String :=
           Intend (F, "Three.", Open_On ("third one"));
      begin
         Do_It
           (F, With_More (On ("first one"), "--closed"), Input => "Did it.");
         Assert (F.Console.Out_Text = "", F.Console.Out_Text);
         Assert
           (Entry_About (F, Entries.Intention_Done, Done).Other = "",
            "done without an experience");
         Do_It (F, With_More (On ("second one"), "--dropped"));
         Do_It (F, Args ("forget", Gone));
         Assert (Intentions_Of (F).Is_Empty, "all three are gone");
         Assert
           (not Ada.Directories.Exists (Store.Experience_Path (Root (F))),
            "no experience");
         Assert
           (Entry_About (F, Entries.Intention_Dropped, Dropped).Target
            = Dropped,
            "recorded");

         Do_It
           (F, With_More (On ("first one"), "--closed"), 1, "Did it again.");
         Assert
           (Has (F.Console.Err_Text, "SYNAPSE_BRAIN_EXPERIENCE"),
            F.Console.Err_Text);
      end;
      Remove (Dir);
   end Intentions_Without_Experience;

   procedure List_The_Intentions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      declare
         Here  : constant String :=
           Synapse.Adapters.Projects.Project_At (F.Vars, ".");
         Of_It : constant String :=
           (if Here = "" then "" else ", about " & Here);
         Old   : constant String :=
           Intend (F, "Old one.", Open_On ("first thing"));
         Over  : constant String :=
           Intend
             (F, "Too late.",
              With_More
                (With_More (Open_On ("late thing"), "--until"),
                 "2026-01-05"));
      begin
         F.Clock.Now := +"2026-01-06T10:00:00Z";
         declare
            Full : constant String :=
              Intend
                (F, "Check the wrappers.",
                 With_More
                   (With_More
                      (With_More
                         (With_More (Open_On ("windows wrappers"), "--before",
                                     "gh release"),
                          "--from", "2026-02-01"),
                       "--until", "2026-02-28"),
                    "--cue", "scoop bucket"));
         begin
            Do_It (F, Args ("list"));
            declare
               Text : constant String := F.Console.Out_Text;
            begin
               Assert
                 (Has
                    (Text,
                     "intentions:" & LF & "  " & Full & " 2026-01-06" & Of_It
                     & ", from 2026-02-01, until 2026-02-28, before gh release"
                     & ": windows wrappers: Check the wrappers. "
                     & "[episode claude:s1]" & LF)
                  and then Has (Text, " scoop bucket" & LF),
                  "all of one, also before it is due: " & Text);
               Assert
                 (Place (Text, Full) < Place (Text, Old)
                  and then Has
                    (Text,
                     Old & " 2026-01-05" & Of_It
                     & ": first thing: Old one. [episode claude:s1]"),
                  "the last made first: " & Text);
               Assert (not Has (Text, Over), "a missed one: " & Text);
            end;
            Do_It (F, Args ("list", "--format", "json"));
            declare
               Text : constant String := F.Console.Out_Text;
            begin
               Assert (Synapse.Core.JSON.Parse (Text).Ok, "JSON: " & Text);
               Assert
                 (Has
                    (Text,
                     """intentions"":[{""id"":""" & Full
                     & """,""matter"":""windows wrappers"","
                     & """text"":""Check the wrappers.""")
                  and then not Has (Text, Over),
                  "the open ones: " & Text);
               declare
                  Object : constant String := Object_Of (Text, Full);
               begin
                  for Member of
                    Lists.Vector'
                      [+"""private"":false",
                       +"""source"":""episode claude:s1""",
                       +"""made"":""2026-01-06T10:00:00Z""",
                       +"""first_day"":""2026-02-01""",
                       +"""last_day"":""2026-02-28""",
                       +"""command"":""gh release""",
                       +"""triggers"":[{""id"":",
                       +"""uses"":0",
                       +"""last_used"":""""",
                       +"""last_woken"":null",
                       +("""certainty"":{""level"":""check_first"","
                         & """why"":""an intention of 2026-01-06""}")]
                  loop
                     Assert
                       (Has (Object, To_String (Member)),
                        To_String (Member) & " in " & Object);
                  end loop;
               end;
            end;
         end;
         Do_It (F, Args ("list", "--topic", "elsewhere"));
         Assert
           (F.Console.Out_Text = "the brain is empty" & LF,
            "none of another topic: " & F.Console.Out_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_The_Intentions;

   procedure Ask_Finds_Intentions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      declare
         Id     : constant String :=
           Intend
             (F, "Check the wrappers.",
              With_More
                (With_More (Open_On ("windows wrappers"), "--before"),
                 "gh release"));
         Over   : constant String :=
           Intend
             (F, "Too late.",
              With_More
                (With_More (Open_On ("old wrappers"), "--until"),
                 "2026-01-05"));
         Secret : constant String :=
           Intend
             (F, "Hide the wrappers.",
              With_More
                (With_More
                   (With_More (Open_On ("hidden wrappers"), "--private"),
                    "--topic", "elsewhere"),
                 "--new-topic"));
      begin
         F.Clock.Now := +"2026-01-06T10:00:00Z";
         Do_It (F, Args ("ask", "wrappers"));
         declare
            Text : constant String := F.Console.Out_Text;
         begin
            Assert
              (Has
                 (Text,
                  "intention " & Id & " Check first (an intention of "
                  & "2026-01-05): windows wrappers: Check the wrappers. "
                  & "(before gh release) [episode claude:s1]" & LF),
               "an open one: " & Text);
            Assert
              (not Has (Text, Over) and then not Has (Text, Secret),
               "neither a missed one nor a private one elsewhere: " & Text);
            Assert (not Has (Text, "nothing found"), "it counts: " & Text);
         end;
         Assert (Base_Of (F).Gaps.Is_Empty, "and leaves no gap");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Ask_Finds_Intentions;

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
      Register_Routine
        (T, Ask_Says_How_Sure_It_Is'Access, "Ask says how sure it is");
      Register_Routine (T, A_Gap_Is_Recorded'Access, "A gap is recorded");
      Register_Routine
        (T, A_Lesson_Before_And_After_A_Nap'Access,
         "Ask finds a lesson before and after a nap");
      Register_Routine
        (T, What_A_Lesson_Holds'Access,
         "A lesson has its cues, its source and its topic");
      Register_Routine
        (T, What_Learn_Refuses'Access, "What learn refuses");
      Register_Routine
        (T, Corrects_Takes_The_Old_One_Out'Access,
         "Corrects takes the old one out");
      Register_Routine
        (T, Corrects_With_The_Same_Text'Access,
         "Corrects with the same text replaces the cues");
      Register_Routine (T, Pin_And_Unpin'Access, "Pin and unpin");
      Register_Routine
        (T, List_In_Its_Order'Access, "List in its order, as text and JSON");
      Register_Routine
        (T, A_Broken_Base'Access,
         "With a broken base only the vault is searched");
      Register_Routine
        (T, A_Nap_Needs_The_Vault'Access, "A nap needs the vault");
      Register_Routine
        (T, Remember_And_Ask'Access, "Ask finds what was remembered");
      Register_Routine
        (T, What_Remember_Refuses'Access, "What remember refuses");
      Register_Routine (T, Another_Topic'Access, "Another topic");
      Register_Routine
        (T, Private_And_Twice'Access,
         "What is private, and what is learned about two topics");
      Register_Routine
        (T, A_Stand_Is_Replaced_By_Its_Id'Access,
         "A stand is replaced only by its id");
      Register_Routine
        (T, A_Stand_Restarts_The_Count'Access,
         "A stand about the topic of the folder restarts the count");
      Register_Routine (T, Forget_And_Unmark'Access, "Forget and unmark");
      Register_Routine (T, Forget_A_Fragment'Access, "Forget a fragment");
      Register_Routine
        (T, A_Lesson_From_An_Experience'Access,
         "A lesson takes the place of the experience it is made from");
      Register_Routine
        (T, List_The_Experiences'Access,
         "List the experiences, as text and JSON");
      Register_Routine
        (T, List_The_Stories'Access,
         "The JSON of list says what happened and how sure it is");
      Register_Routine
        (T, Sleep_Needs_Its_Switch'Access, "Sleep runs only when it is on");
      Register_Routine
        (T, The_Light_Sleep_Needs_No_Vault'Access,
         "The light sleep needs no vault");
      Register_Routine
        (T, The_Light_Sleep_Comes_First_Once_A_Day'Access,
         "The light sleep comes before the deep one, once a day");
      Register_Routine
        (T, Sleep_Only_Reads_The_Vault'Access,
         "Sleep only reads the vault");
      Register_Routine
        (T, Only_Opencode_Gets_Its_Settings'Access,
         "Only OpenCode's session gets its settings");
      Register_Routine
        (T, A_Stand_Run_Needs_Its_Switches'Access,
         "A stand run needs its switches");
      Register_Routine
        (T, A_Stand_Run_Asks_The_Harness'Access,
         "A stand run asks the harness of the session");
      Register_Routine
        (T, An_Intention_Is_Made'Access, "An intention is made");
      Register_Routine
        (T, What_An_Intention_Refuses'Access, "What an intention refuses");
      Register_Routine
        (T, A_Done_Intention'Access, "A done intention");
      Register_Routine
        (T, A_Dropped_Intention'Access, "A dropped intention");
      Register_Routine
        (T, Intentions_Without_Experience'Access,
         "Intentions with experiences off");
      Register_Routine
        (T, List_The_Intentions'Access,
         "List the intentions, as text and JSON");
      Register_Routine
        (T, Ask_Finds_Intentions'Access, "Ask finds intentions");
      Register_Routine
        (T, Reports_Of_Sleep_Runs'Access,
         "Report prints the last day or the named one");
   end Register_Tests;

end Synapse.Commands.Brain.Tests;
