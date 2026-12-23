with Ada.Directories;

with AUnit.Assertions;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Test_Scratch;

package body Synapse.Adapters.Brain_Settings.Tests is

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
      Assert (not Load (V).Sleep, "the sleep run is off by itself");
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
         "SYNAPSE_BRAIN_SLEEP=on" & LF & "SYNAPSE_BRAIN_EVICT=random" & LF &
         "SYNAPSE_BRAIN_SIZE=50" & LF & "SYNAPSE_BRAIN_SHOWN=3" & LF &
         "SYNAPSE_BRAIN_SLEEP_TOKENS=0" & LF);
      Assert
        (Load (V) =
         (Enabled => True, Lookup => False, Stop => False, Sleep => True,
          Evict   => Random, Size => 50, Shown => 3, Sleep_Tokens => 0),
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
      Assert (Load (V) = Settings'(others => <>), "all the defaults");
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
      V.Set ("SYNAPSE_BRAIN_SLEEP", "on");
      declare
         Loaded : constant Settings := Load (V);
      begin
         Assert (not Loaded.Enabled, "the brain");
         Assert (not Loaded.Lookup, "the lookup");
         Assert (not Loaded.Stop, "the stop");
         Assert (not Loaded.Sleep, "the sleep run");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Everything_Is_Off_When_The_Brain_Is_Off;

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
   end Register_Tests;

end Synapse.Adapters.Brain_Settings.Tests;
