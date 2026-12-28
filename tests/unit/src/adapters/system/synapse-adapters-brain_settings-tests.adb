with Ada.Strings.Unbounded;
with Ada.Directories;

with AUnit.Assertions;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Test_Scratch;

package body Synapse.Adapters.Brain_Settings.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  Writes the synapse.conf of the home directory Dir.
   procedure Conf (Dir : Scratch; Text : String) is
   begin
      Ada.Directories.Create_Path (Path (Dir, ".claude"));
      File_Bytes.Write (Path (Dir, ".claude/synapse.conf"), Text);
   end Conf;

   procedure The_Defaults_When_Nothing_Sets_Them
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      Assert (Load (V) = Settings'(others => <>), "the defaults");
      Assert (Load (V).Sleep = Light, "the light sleep runs by itself");
      Assert (Load (V).Stand_Turns = 5, "a stand every 5 turns");
      Assert (Load (V).Experience, "experience is on by itself");
      Assert
        (Load (V).Experience_Episode = 5
         and then Load (V).Experience_Size = 100
         and then Load (V).Experience_Days = 30
         and then Load (V).Experience_Small_Days = 7,
         "the numbers of experience");
      Assert (Load (V).Intention_Size = 10, "10 intentions of a topic");
      Assert (Load (V).Personality, "the personality is on by itself");
      Assert
        (Load (V).Personality_Evict = Oldest,
         "the oldest trait leaves by itself");
      Assert
        (Load (V).Irreversible.Is_Empty, "no commands of one's own");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Defaults_When_Nothing_Sets_Them;

   procedure The_File_Sets_Every_Setting (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      Conf
        (Dir,
         "SYNAPSE_BRAIN_LOOKUP=off" & LF & "SYNAPSE_BRAIN_STOP=off" & LF &
         "SYNAPSE_BRAIN_IRREVERSIBLE="" docker push,, deploy ,""" & LF &
         "SYNAPSE_BRAIN_SLEEP=deep" & LF & "SYNAPSE_BRAIN_EVICT=random" & LF &
         "SYNAPSE_BRAIN_SIZE=50" & LF & "SYNAPSE_BRAIN_SHOWN=3" & LF &
         "SYNAPSE_BRAIN_SLEEP_TOKENS=0" & LF &
         "SYNAPSE_BRAIN_STAND_TURNS=8" & LF &
         "SYNAPSE_BRAIN_EXPERIENCE=off" & LF &
         "SYNAPSE_BRAIN_EXPERIENCE_SESSION=4" & LF &
         "SYNAPSE_BRAIN_EXPERIENCE_SIZE=60" & LF &
         "SYNAPSE_BRAIN_EXPERIENCE_DAYS=20" & LF &
         "SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS=3" & LF &
         "SYNAPSE_BRAIN_INTENTION_SIZE=4" & LF &
         "SYNAPSE_PERSONALITY=off" & LF &
         "SYNAPSE_PERSONALITY_EVICT=random" & LF);
      Assert
        (Load (V) =
         (Enabled => True, Lookup => False, Stop => False,
          Irreversible          =>
            [To_Unbounded_String ("docker push"),
             To_Unbounded_String ("deploy")],
          Sleep                 => Deep,
          Evict   => Random, Size => 50, Shown => 3, Sleep_Tokens => 0,
          Stand_Turns           => 8,
          Experience            => False,
          Experience_Episode    => 4,
          Experience_Size       => 60,
          Experience_Days       => 20,
          Experience_Small_Days => 3,
          Intention_Size        => 4,
          Personality           => False,
          Personality_Evict     => Random),
         "each value is the file's");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_File_Sets_Every_Setting;

   procedure A_Variable_Wins_Over_The_File (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      Conf
        (Dir,
         "SYNAPSE_BRAIN_LOOKUP=on" & LF & "SYNAPSE_BRAIN_SIZE=50" & LF);
      V.Set ("SYNAPSE_BRAIN_LOOKUP", "off");
      V.Set ("SYNAPSE_BRAIN_SIZE", "70");
      Assert (not Load (V).Lookup, "the variable's switch");
      Assert (Load (V).Size = 70, "the variable's number");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Variable_Wins_Over_The_File;

   procedure A_Value_That_Does_Not_Fit_Is_The_Default
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      V.Set ("SYNAPSE_BRAIN", "maybe");
      V.Set ("SYNAPSE_BRAIN_LOOKUP", "0");
      V.Set ("SYNAPSE_BRAIN_STOP", "OFF");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "1");
      V.Set ("SYNAPSE_BRAIN_EVICT", "newest");
      V.Set ("SYNAPSE_BRAIN_SIZE", "0");
      V.Set ("SYNAPSE_BRAIN_SHOWN", "two");
      V.Set ("SYNAPSE_BRAIN_SLEEP_TOKENS", "9999999999");
      V.Set ("SYNAPSE_BRAIN_STAND_TURNS", "five");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE", "yes");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE_SESSION", "0");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE_SIZE", "0");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE_DAYS", "0");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS", "0");
      V.Set ("SYNAPSE_BRAIN_INTENTION_SIZE", "0");
      V.Set ("SYNAPSE_PERSONALITY", "no");
      V.Set ("SYNAPSE_PERSONALITY_EVICT", "newest");
      Assert (Load (V) = Settings'(others => <>), "all the defaults");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "on");
      Assert (Load (V).Sleep = Light, "on is no word of the sleep");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "off");
      Assert (Load (V).Sleep = Off, "off is one");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Value_That_Does_Not_Fit_Is_The_Default;

   procedure Everything_Is_Off_When_The_Brain_Is_Off
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      V.Set ("SYNAPSE_BRAIN", "off");
      V.Set ("SYNAPSE_BRAIN_LOOKUP", "on");
      V.Set ("SYNAPSE_BRAIN_STOP", "on");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
      V.Set ("SYNAPSE_PERSONALITY", "on");
      declare
         Loaded : constant Settings := Load (V);
      begin
         Assert (not Loaded.Enabled, "the brain");
         Assert (not Loaded.Lookup, "the lookup");
         Assert (not Loaded.Stop, "the stop");
         Assert (Loaded.Sleep = Off, "the sleep");
         Assert (not Loaded.Experience, "experience");
         Assert (not Loaded.Personality, "the personality");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Everything_Is_Off_When_The_Brain_Is_Off;

   procedure The_Brain_Writes_A_Stand_Only_With_The_Deep_Sleep
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      Assert (not Writes_Stand (Load (V)), "not with the light sleep");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "off");
      Assert (not Writes_Stand (Load (V)), "not without a sleep");
      V.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
      Assert (Writes_Stand (Load (V)), "with the deep sleep");
      V.Set ("SYNAPSE_BRAIN_STAND_TURNS", "0");
      Assert (Load (V).Stand_Turns = 0, "0 is kept");
      Assert (not Writes_Stand (Load (V)), "not with 0 turns");
      V.Set ("SYNAPSE_BRAIN_STAND_TURNS", "1");
      Assert (Writes_Stand (Load (V)), "with 1 turn");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Assert (not Writes_Stand (Load (V)), "not without experience");
      V.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
      V.Set ("SYNAPSE_BRAIN", "off");
      Assert (not Writes_Stand (Load (V)), "not with the brain off");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Brain_Writes_A_Stand_Only_With_The_Deep_Sleep;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.Brain_Settings");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Defaults_When_Nothing_Sets_Them'Access,
         "The defaults when nothing sets them");
      Register_Routine
        (T, The_File_Sets_Every_Setting'Access,
         "The file sets every setting");
      Register_Routine
        (T, A_Variable_Wins_Over_The_File'Access,
         "A variable wins over the file");
      Register_Routine
        (T, A_Value_That_Does_Not_Fit_Is_The_Default'Access,
         "A value that does not fit is the default");
      Register_Routine
        (T, Everything_Is_Off_When_The_Brain_Is_Off'Access,
         "Everything is off when the brain is off");
      Register_Routine
        (T, The_Brain_Writes_A_Stand_Only_With_The_Deep_Sleep'Access,
         "The brain writes a stand only with the deep sleep");
   end Register_Tests;

end Synapse.Adapters.Brain_Settings.Tests;
