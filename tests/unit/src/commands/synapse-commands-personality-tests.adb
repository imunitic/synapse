with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Personalities;
with Synapse.Brain.Store;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Commands.Personality.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Store renames Synapse.Brain.Store;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Lists_Of_Forms is array (Positive range <>) of Lists.Vector;

   LF : constant Character := Character'Val (10);

   Seed_Words  : constant String := "Curious, dry, likes old maps.";
   Trait_Words : constant String := "Compares a bug with a detective story.";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Path_Of (F : Fixture) return String is
     (Store.Personality_Path (Synapse.Adapters.Work_Dirs.Root (F.Vars)));

   function File_Text (F : Fixture) return String is
     (Synapse.Adapters.File_Bytes.Read (Path_Of (F), 1_000_000));

   procedure Set_Up (F : in out Fixture; Dir : Scratch) is
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00Z";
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

   --  Fails with one line that has Why in it.
   procedure Refused
     (F     : aliased in out Fixture;
      Args  : Lists.Vector;
      Why   : String;
      Input : String := "")
   is
   begin
      Do_It (F, Args, 1, Input);
      declare
         Text : constant String := F.Console.Err_Text;
      begin
         Assert
           (Has (Text, "synapse personality: ") and then Has (Text, Why)
            and then Ada.Strings.Fixed.Count (Text, [1 => LF]) = 1,
            Why & ": " & Text);
      end;
   end Refused;

   function Notice (Text, Session : String) return Lists.Vector is
     (Args ("notice", Text, "--session", Session));

   --  Notices Text in three sessions of three harnesses, on the three days
   --  from Day on. Text enters with the last one.
   procedure Let_In
     (F : aliased in out Fixture; Text : String; Day : Positive)
   is
      function Two (N : Positive) return String is
        (Ada.Strings.Fixed.Tail
           (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left), 2, '0'));
   begin
      for I in 0 .. 2 loop
         F.Clock.Now := +("2026-01-" & Two (Day + I) & "T10:00:00Z");
         Do_It
           (F,
            Notice
              (Text,
               (case I is
                  when 0      => "claude:s1",
                  when 1      => "codex:s2",
                  when others => "opencode:s3")));
      end loop;
   end Let_In;

   procedure Help_And_Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Do_It (F, Args ("--help"));
      Assert
        (Has (F.Console.Err_Text, "usage: synapse personality seed"),
         "usage");
      Do_It (F, Args ("notice", "--help"));
      Assert (Run (Env (F), Lists.Vectors.Empty_Vector) = 2, "no form");
      Do_It (F, Args ("grow"), 2);
      Do_It (F, Args ("seed", "two", "texts"), 2);
      Do_It (F, Args ("seed", "--file"), 2);
      Do_It (F, Args ("notice"), 2);
      Do_It (F, Args ("notice", Trait_Words), 2);
      Do_It (F, Args ("notice", Trait_Words, "--session"), 2);
      Do_It (F, Notice (Trait_Words, "vim:s1"), 2);
      Do_It (F, Notice (Trait_Words, "claude:"), 2);
      Do_It (F, Notice (Trait_Words, "s1"), 2);
      Do_It (F, Args ("show", "all"), 2);
      Do_It (F, Args ("show", "--format"), 2);
      Do_It (F, Args ("show", "--format", "xml"), 2);
      Do_It (F, Args ("show", "--format", "json", "x"), 2);
      Do_It (F, Args ("log", "all"), 2);
      Do_It (F, Args ("reset", "2026-01-05"), 2);
      Do_It (F, Args ("reset", "--to"), 2);
      Do_It (F, Args ("reset", "--to", "yesterday"), 2);
   end Help_And_Usage_Errors;

   procedure Switched_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure All_Refused (Setting : String) is
      begin
         for Form of
           Lists.Vector'[+"seed", +"notice", +"show", +"log", +"reset"]
         loop
            Refused
              (F, Args (To_String (Form)), "switched off (" & Setting & ")");
         end loop;
         Refused
           (F, Args ("show", "--format", "json"),
            "switched off (" & Setting & ")");
         Do_It (F, Args ("--help"));
      end All_Refused;
   begin
      Set_Up (F, Dir);
      F.Vars.Set ("SYNAPSE_PERSONALITY", "off");
      All_Refused ("SYNAPSE_PERSONALITY");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      All_Refused ("SYNAPSE_BRAIN");
      Assert (not Ada.Directories.Exists (Path_Of (F)), "nothing is written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Switched_Off;

   procedure Three_Ways_To_Seed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Seeds with List and expects the seed Seed_Words.
      procedure Seeds
        (List : Lists.Vector; Input : String := ""; File : Boolean := False)
      is
         Dir  : constant Scratch := Make;
         F    : aliased Fixture;
         Form : Lists.Vector := List;
      begin
         Set_Up (F, Dir);
         if File then
            Synapse.Adapters.File_Bytes.Write
              (Path (Dir, "seed.txt"), Seed_Words & LF);
            Form.Append (+Path (Dir, "seed.txt"));
         end if;
         Do_It (F, Form, Input => Input);
         Assert
           (Has (F.Console.Out_Text, "a personality has begun"),
            "says so: " & F.Console.Out_Text);
         Do_It (F, Args ("show"));
         Assert
           (F.Console.Out_Text =
            "The seed of 2026-01-05, still a part of the personality:" & LF &
            "  " & Seed_Words & LF & LF & "No trait has formed yet." & LF,
            "the seed: " & F.Console.Out_Text);
         Remove (Dir);
      exception
         when others =>
            Remove (Dir);
            raise;
      end Seeds;
   begin
      Seeds (Args ("seed", "  " & Seed_Words & LF));
      Seeds (Args ("seed"), Input => LF & Seed_Words & LF);
      Seeds (Args ("seed", "--file"), File => True);
   end Three_Ways_To_Seed;

   procedure What_Seed_Refuses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Refused (F, Args ("seed"), "it is empty", Input => " " & LF);
      Refused (F, Args ("seed", [1 .. 2_001 => 'a']), "more than 2000");
      Refused (F, Args ("seed", "password=hunter2"), "a secret");
      Refused
        (F, Args ("seed", "--file", Path (Dir, "gone.txt")), "cannot read");
      Assert (not Ada.Directories.Exists (Path_Of (F)), "nothing is written");

      Do_It (F, Args ("seed", Seed_Words));
      declare
         Before : constant String := File_Text (F);
      begin
         Refused
           (F, Args ("seed", "Another one."), "`synapse personality reset`");
         Assert (File_Text (F) = Before, "the first one stays");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Seed_Refuses;

   procedure Without_A_Personality (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      for Form of
        Lists_Of_Forms'
          [Notice (Trait_Words, "claude:s1"), Args ("show"), Args ("log"),
           Args ("reset")]
      loop
         Refused (F, Form, "`synapse personality seed`");
      end loop;

      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Path_Of (F)));
      Synapse.Adapters.File_Bytes.Write (Path_Of (F), "broken" & LF);
      Refused (F, Args ("show"), "cannot be read");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Personality;

   procedure Notice_By_Text_And_Id (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      Id  : constant String :=
        Synapse.Brain.Personalities.Id_For (Trait_Words);
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", Seed_Words));
      Do_It (F, Notice (" " & Trait_Words & LF, "claude:s1"));
      Assert (F.Console.Out_Text = Id & LF, "its id: " & F.Console.Out_Text);
      Assert (Has (File_Text (F), """episode claude:s1"""), "the session");
      declare
         Before : constant String := File_Text (F);
      begin
         Do_It (F, Notice (Trait_Words, "claude:s1"));
         Assert (F.Console.Out_Text = Id & LF, "twice is no failure");
         Do_It (F, Notice (Id, "claude:s1"));
         Assert (File_Text (F) = Before, "but changes nothing");

         Refused (F, Notice ("p-00000000", "claude:s1"), "no trait p-0000");
         Refused (F, Notice ("p-12", "claude:s1"), "no trait p-12");
         Refused (F, Notice ("password=hunter2", "claude:s1"), "a secret");
         Refused (F, Notice (" ", "claude:s1"), "it is empty");
         Refused
           (F, Notice ([1 .. 201 => 'a'], "claude:s1"), "more than 200");
         Assert (File_Text (F) = Before, "nothing refused is written");
      end;

      --  The text and the id count for the same one.
      F.Clock.Now := +"2026-01-06T10:00:00Z";
      Do_It (F, Notice (Trait_Words, "codex:s2"));
      Do_It (F, Args ("show"));
      Assert
        (Has (F.Console.Out_Text, "No trait has formed yet.")
         and then
           Has
             (F.Console.Out_Text,
              "Noted, but not shown often enough yet:" & LF & "- " &
              Trait_Words & " [" & Id &
              "] shown in 2 of 3 sessions, on 2 of 3 days" & LF),
         "what is noted: " & F.Console.Out_Text);
      F.Clock.Now := +"2026-01-07T10:00:00Z";
      Do_It (F, Notice (Id, "opencode:s3"));
      Assert
        (F.Console.Out_Text =
         Id & LF & "it is a part of the personality now" & LF,
         "it entered: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Notice_By_Text_And_Id;

   procedure Show_And_Log (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Other : constant String := "Ends a long day with a pun.";
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", "Curious." & LF & "Dry."));
      Let_In (F, Trait_Words, Day => 5);
      Let_In (F, Other, Day => 8);
      Do_It (F, Args ("show"));
      Assert
        (F.Console.Out_Text =
         "The seed of 2026-01-05, still a part of the personality:" & LF &
         "  Curious." & LF & "  Dry." & LF & LF &
         "The traits, the newest first:" & LF &
         "- " & Other & " [" & Synapse.Brain.Personalities.Id_For (Other) &
         "] since 2026-01-10, shown in 3 sessions, last on 2026-01-10" & LF &
         "- " & Trait_Words & " [" &
         Synapse.Brain.Personalities.Id_For (Trait_Words) &
         "] since 2026-01-07, shown in 3 sessions, last on 2026-01-07" & LF,
         "show: " & F.Console.Out_Text);

      Do_It (F, Args ("log"));
      Assert
        (F.Console.Out_Text =
         "2026-01-05T10:00:00Z seed: Curious. Dry." & LF &
         "2026-01-07T10:00:00Z entered: " & Trait_Words &
         " (episode claude:s1, episode codex:s2, episode opencode:s3)" & LF &
         "2026-01-10T10:00:00Z entered: " & Other &
         " (episode claude:s1, episode codex:s2, episode opencode:s3)" & LF,
         "log: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_And_Log;

   procedure Show_Lists_Noted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Far    : constant String := "Ends a long day with a pun.";
      Nearer : constant String := "Asks what a name used to be.";

      function Line (Text, Progress : String) return String is
        ("- " & Text & " [" & Synapse.Brain.Personalities.Id_For (Text) &
         "] shown in " & Progress & LF);
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", Seed_Words));
      Do_It (F, Notice (Trait_Words, "claude:s1"));
      Do_It (F, Notice (Trait_Words, "claude:s2"));
      Do_It (F, Notice (Trait_Words, "claude:s3"));
      Do_It (F, Notice (Nearer, "claude:s1"));
      F.Clock.Now := +"2026-01-06T10:00:00Z";
      Do_It (F, Notice (Trait_Words, "codex:s4"));
      Do_It (F, Notice (Nearer, "codex:s4"));

      --  The one that showed last is still the farthest from entering.
      F.Clock.Now := +"2026-01-07T10:00:00Z";
      Do_It (F, Notice (Far, "claude:s5"));
      Do_It (F, Args ("show"));
      Assert
        (F.Console.Out_Text =
         "The seed of 2026-01-05, still a part of the personality:" & LF &
         "  " & Seed_Words & LF & LF & "No trait has formed yet." & LF & LF &
         "Noted, but not shown often enough yet:" & LF &
         Line (Trait_Words, "3 of 3 sessions, on 2 of 3 days") &
         Line (Nearer, "2 of 3 sessions, on 2 of 3 days") &
         Line (Far, "1 of 3 sessions, on 1 of 3 days"),
         "the closest first: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_Lists_Noted;

   procedure Show_As_Json (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Other : constant String := "Ends a long day with a pun.";
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", Seed_Words));
      F.Clock.Now := +"2026-01-05T12:00:00Z";
      Do_It (F, Args ("reset"));
      Let_In (F, Trait_Words, Day => 6);
      F.Clock.Now := +"2026-01-09T10:00:00Z";
      Do_It (F, Notice (Other, "claude:s4"));
      Do_It (F, Args ("show", "--format", "json"));
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-personality/v1""," &
         """limits"":{""places"":12,""sessions"":3,""days"":3}," &
         """evict"":""oldest"",""next_to_go"":null," &
         """seed"":{""id"":""" &
         Synapse.Brain.Personalities.Id_For (Seed_Words) &
         """,""text"":""" & Seed_Words & """,""state"":""in""," &
         """entered"":""2026-01-05T10:00:00Z"",""sessions"":0,""days"":0," &
         """last_shown"":""2026-01-05T12:00:00Z"",""sightings"":[]," &
         """spans"":[{""from"":""2026-01-05T10:00:00Z"",""to"":null}]}," &
         """traits"":[{""id"":""" &
         Synapse.Brain.Personalities.Id_For (Trait_Words) &
         """,""text"":""" & Trait_Words & """,""state"":""in""," &
         """entered"":""2026-01-08T10:00:00Z"",""sessions"":3,""days"":3," &
         """last_shown"":""2026-01-08T10:00:00Z"",""sightings"":[" &
         "{""at"":""2026-01-06T10:00:00Z"",""harness"":""claude""," &
         """session"":""s1""}," &
         "{""at"":""2026-01-07T10:00:00Z"",""harness"":""codex""," &
         """session"":""s2""}," &
         "{""at"":""2026-01-08T10:00:00Z"",""harness"":""opencode""," &
         """session"":""s3""}]," &
         """spans"":[{""from"":""2026-01-08T10:00:00Z"",""to"":null}]}," &
         "{""id"":""" & Synapse.Brain.Personalities.Id_For (Other) &
         """,""text"":""" & Other & """,""state"":""on_the_way""," &
         """entered"":"""",""sessions"":1,""days"":1," &
         """last_shown"":""2026-01-09T10:00:00Z"",""sightings"":[" &
         "{""at"":""2026-01-09T10:00:00Z"",""harness"":""claude""," &
         """session"":""s4""}],""spans"":[]}]," &
         """resets"":[{""at"":""2026-01-05T12:00:00Z"",""to"":null}]}" & LF,
         "json: " & F.Console.Out_Text);
      Do_It (F, Args ("show", "--format", "text"));
      Assert (Has (F.Console.Out_Text, "The seed of 2026-01-05"), "text");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_As_Json;

   procedure Show_As_Json_Without_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("show", "--format", "json"));
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-personality/v1""," &
         """limits"":{""places"":12,""sessions"":3,""days"":3}," &
         """evict"":""oldest"",""next_to_go"":null," &
         """seed"":null,""traits"":[],""resets"":[]}" & LF,
         "nothing yet: " & F.Console.Out_Text);
      Refused
        (F, Args ("show", "--format", "text"), "`synapse personality seed`");

      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Path_Of (F)));
      Synapse.Adapters.File_Bytes.Write (Path_Of (F), "broken" & LF);
      Refused (F, Args ("show", "--format", "json"), "cannot be read");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_As_Json_Without_One;

   procedure One_Goes_When_It_Is_Full (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", Seed_Words));
      for I in 1 .. Synapse.Brain.Personalities.Most_Traits loop
         Let_In (F, "Trait number" & I'Image & ".", Day => 5 + I);
      end loop;
      Assert
        (Has
           (F.Console.Out_Text, "one had to go for it: " & Seed_Words & LF)
         and then
           Has (F.Console.Out_Text, "it is a part of the personality now"),
         "the seed goes: " & F.Console.Out_Text);
      Do_It (F, Args ("show"));
      Assert
        (Has (F.Console.Out_Text, "of which nothing is left:" & LF & "  " &
              Seed_Words),
         "the seed is still named: " & F.Console.Out_Text);
      Do_It (F, Args ("log"));
      Assert (Has (F.Console.Out_Text, " left: " & Seed_Words & LF), "log");

      --  The setting of the personality counts, not that of the brain.
      F.Vars.Set ("SYNAPSE_BRAIN_EVICT", "random");
      Do_It (F, Args ("show", "--format", "json"));
      Assert
        (Has
           (F.Console.Out_Text,
            """evict"":""oldest"",""next_to_go"":""" &
            Synapse.Brain.Personalities.Id_For ("Trait number 1.") & """"),
         "the one that goes next: " & F.Console.Out_Text);
      Assert (Has (F.Console.Out_Text, """state"":""left"""), "the seed left");
      F.Vars.Set ("SYNAPSE_PERSONALITY_EVICT", "random");
      Do_It (F, Args ("show", "--format", "json"));
      Assert
        (Has
           (F.Console.Out_Text, """evict"":""random"",""next_to_go"":null"),
         "nobody knows which: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end One_Goes_When_It_Is_Full;

   procedure Reset_And_To_A_Date (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Do_It (F, Args ("seed", Seed_Words));
      Let_In (F, Trait_Words, Day => 5);
      F.Clock.Now := +"2026-01-08T10:00:00Z";
      Do_It (F, Args ("reset"));
      Assert (Has (F.Console.Out_Text, "back to its seed"), "says so");
      Do_It (F, Args ("show"));
      Assert (not Has (F.Console.Out_Text, Trait_Words), "the trait is gone");

      F.Clock.Now := +"2026-01-09T10:00:00Z";
      Do_It (F, Args ("reset", "--to", "2026-01-07"));
      Assert
        (Has (F.Console.Out_Text, "back to the end of 2026-01-07"),
         "names the day: " & F.Console.Out_Text);
      Do_It (F, Args ("show"));
      Assert (Has (F.Console.Out_Text, Trait_Words), "the trait is back");
      Refused
        (F, Args ("reset", "--to", "2026-01-04"),
         "no personality yet on 2026-01-04");

      Do_It (F, Args ("log"));
      Assert
        (Has
           (F.Console.Out_Text,
            "2026-01-08T10:00:00Z reset to the seed" & LF &
            "2026-01-09T10:00:00Z reset to the end of 2026-01-07" & LF),
         "both are in the log: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Reset_And_To_A_Date;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Personality");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Help_And_Usage_Errors'Access, "Help and usage errors");
      Register_Routine
        (T, Switched_Off'Access, "Switched off only the help answers");
      Register_Routine
        (T, Three_Ways_To_Seed'Access,
         "A seed as an argument, on standard input and from a file");
      Register_Routine (T, What_Seed_Refuses'Access, "What seed refuses");
      Register_Routine
        (T, Without_A_Personality'Access,
         "Without a personality the others name seed");
      Register_Routine
        (T, Notice_By_Text_And_Id'Access,
         "Notice takes a text or an id, once for each session");
      Register_Routine
        (T, Show_And_Log'Access, "Show and log have what entered");
      Register_Routine
        (T, Show_Lists_Noted'Access, "Show lists what is noted");
      Register_Routine (T, Show_As_Json'Access, "Show as JSON");
      Register_Routine
        (T, Show_As_Json_Without_One'Access,
         "Show as JSON without a personality");
      Register_Routine
        (T, One_Goes_When_It_Is_Full'Access,
         "One goes when it is full, also the seed");
      Register_Routine
        (T, Reset_And_To_A_Date'Access,
         "Reset to the seed and to a date");
   end Register_Tests;

end Synapse.Commands.Personality.Tests;
