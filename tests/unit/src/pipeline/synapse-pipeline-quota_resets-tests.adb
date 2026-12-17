with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Commands.Zone_Offsets;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.System_Files;
with Synapse.Pipeline.System_Process;

package body Synapse.Pipeline.Quota_Resets.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Ada.Calendar.Time;
   use type Ada.Calendar.Time_Zones.Time_Offset;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  Knows two zones.
   type Table is limited new Zones with null record;

   overriding
   function Offset_Of
     (Z : in out Table; Name : String) return Offset_Options.Option
   is (if Name = "Europe/Zurich"
       then Offset_Options.Of_Value (60)
       elsif Name = "America/New_York"
       then Offset_Options.Of_Value (-300)
       else Offset_Options.None);

   function Read (Text : String) return Ada.Calendar.Time
   is (Timestamps.Time_Of (Text).Value);

   --  Text, seen at Now, is the moment Expected, or nothing when that is "".
   procedure Check (Text, Now, Expected : String) is
      Names : Table;
      Got   : constant Timestamps.Time_Options.Option :=
        Next_Reset (Text, Read (Now), Names);
      Shown : constant String :=
        "'" & Text & "' at " & Now & ": "
        & (if Got.Found then Timestamps.Image (Got.Value) else "nothing");
   begin
      if Expected = "" then
         Assert (not Got.Found, Shown);
      else
         Assert (Got.Found and then Got.Value = Read (Expected), Shown);
      end if;
   end Check;

   procedure Each_Form_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Now   : constant String := "2026-12-17T10:20:30+01:00";
      Three : constant String := "2026-12-17T15:00:00+01:00";
      Later : constant String := "2026-12-20T15:00:00+01:00";
   begin
      Check ("3pm (Europe/Zurich)", Now, Three);
      Check ("3PM (Europe/Zurich)", Now, Three);
      Check (" 3 pm(Europe/Zurich) ", Now, Three);
      Check ("15:00 (Europe/Zurich)", Now, Three);
      Check ("3:30pm (Europe/Zurich)", Now, "2026-12-17T15:30:00+01:00");
      Check ("12pm (Europe/Zurich)", Now, "2026-12-17T12:00:00+01:00");
      Check ("12am (Europe/Zurich)", Now, "2026-12-18T00:00:00+01:00");
      Check ("3pm (America/New_York)", Now, "2026-12-17T15:00:00-05:00");
      Check ("Dec 20, 3pm (Europe/Zurich)", Now, Later);
      Check ("Dec 20 at 3pm (Europe/Zurich)", Now, Later);
      Check ("Dec 20, 15:00 (Europe/Zurich)", Now, Later);
   end Each_Form_Is_Read;

   procedure Without_A_Zone_It_Is_Local_Time (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Names : Table;
      Now   : constant Ada.Calendar.Time :=
        Ada.Calendar.Time_Of (2026, 12, 17, 10 * 3_600.0);

      procedure Check_Local (Text : String; Expected : Ada.Calendar.Time) is
         Got : constant Timestamps.Time_Options.Option :=
           Next_Reset (Text, Now, Names);
      begin
         Assert (Got.Found and then Got.Value = Expected, Text);
      end Check_Local;

      Three : constant Duration := 15 * 3_600.0;
   begin
      Check_Local ("3pm", Ada.Calendar.Time_Of (2026, 12, 17, Three));
      Check_Local
        ("3:30pm", Ada.Calendar.Time_Of (2026, 12, 17, Three + 1_800.0));
      Check_Local ("15:00", Ada.Calendar.Time_Of (2026, 12, 17, Three));
      Check_Local ("Dec 20, 3pm", Ada.Calendar.Time_Of (2026, 12, 20, Three));
      Check_Local
        ("Dec 20 at 3pm", Ada.Calendar.Time_Of (2026, 12, 20, Three));
   end Without_A_Zone_It_Is_Local_Time;

   procedure Over_Midnight (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        ("2am (Europe/Zurich)", "2026-12-17T23:10:00+01:00",
         "2026-12-18T02:00:00+01:00");
      --  It is the next day already in Zurich.
      Check
        ("2am (Europe/Zurich)", "2026-12-17T23:30:00Z",
         "2026-12-18T02:00:00+01:00");
   end Over_Midnight;

   procedure Over_New_Year (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Now : constant String := "2026-12-31T22:00:00+01:00";
   begin
      Check ("1am (Europe/Zurich)", Now, "2027-01-01T01:00:00+01:00");
      Check ("Jan 2, 3pm (Europe/Zurich)", Now, "2027-01-02T15:00:00+01:00");
      Check
        ("Dec 31, 11pm (Europe/Zurich)", "2027-01-01T00:10:00+01:00", "");
   end Over_New_Year;

   procedure One_That_Has_Just_Passed_Is_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Three : constant String := "3pm (Europe/Zurich)";
   begin
      Check (Three, "2026-12-17T15:00:00+01:00", "");
      Check (Three, "2026-12-17T15:59:59+01:00", "");
      Check
        (Three, "2026-12-17T16:00:00+01:00", "2026-12-18T15:00:00+01:00");
      --  Yesterday's, shortly after midnight.
      Check ("11:30pm (Europe/Zurich)", "2026-12-18T00:10:00+01:00", "");
      Check
        ("Dec 17, 3pm (Europe/Zurich)", "2026-12-17T15:00:01+01:00", "");
      --  A date that has passed is not the next year's.
      Check
        ("Dec 17, 3pm (Europe/Zurich)", "2026-12-19T15:00:00+01:00", "");
   end One_That_Has_Just_Passed_Is_None;

   procedure What_Is_No_Time_Is_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check_None (Text : String) is
      begin
         Check (Text, "2026-12-17T10:00:00+01:00", "");
      end Check_None;
   begin
      Check_None ("3pm (Nowhere/At_All)");
      Check_None ("3pm ()");
      Check_None ("3pm (Europe/Zurich");
      Check_None ("3pm (Europe/Zurich) or so");
      Check_None ("");
      Check_None ("(Europe/Zurich)");
      Check_None ("soon");
      Check_None ("in 3 hours");
      Check_None ("pm");
      Check_None ("3");
      Check_None ("0am");
      Check_None ("13pm");
      Check_None ("24:00");
      Check_None ("15:60");
      Check_None ("15:0");
      Check_None ("15:00:00");
      Check_None (":30pm");
      Check_None ("Dec 20");
      Check_None ("Dec 20,");
      Check_None ("Dec, 3pm");
      Check_None ("Dec 32, 3pm");
      Check_None ("Feb 30, 3pm");
      Check_None ("Ecj 20, 3pm");
      Check_None ("December 20, 3pm");
      Check_None (", 3pm");
      Check_None (" at 3pm");
   end What_Is_No_Time_Is_None;

   procedure The_Zones_Of_The_System_Are_Asked (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files    : aliased Fake_Files.Fake_Files;
      Sessions : aliased Fake_Process.Fake_Process;
      Names    :
        Commands.Zone_Offsets.System_Zones (Files'Access, Sessions'Access);

      procedure Check_Printed
        (Printed : String;
         Found   : Boolean;
         Minutes : Ada.Calendar.Time_Zones.Time_Offset := 0;
         Code    : Integer := 0)
      is
      begin
         Sessions.Outcomes.Append (Fake_Process.Exited (Printed, Code));
         declare
            Got : constant Offset_Options.Option :=
              Names.Offset_Of ("Europe/Zurich");
         begin
            Assert
              (Got.Found = Found
               and then (not Found or else Got.Value = Minutes),
               "printed '" & Printed & "'");
         end;
      end Check_Printed;

      LF : constant Character := Character'Val (10);
   begin
      Assert
        (not Names.Offset_Of ("Europe/Zurich").Found,
         "a system without that zone");
      Files.Add_File ("/usr/share/zoneinfo/Europe/Zurich", "");
      Files.Add_File ("/usr/share/zoneinfo/../secret", "");
      Assert (not Names.Offset_Of ("../secret").Found, "no name of a zone");
      Assert (not Names.Offset_Of ("Europe").Found, "a directory");
      Assert (not Names.Offset_Of ("").Found, "no name");
      Assert (Sessions.Requests.Is_Empty, "nothing was run for them");

      Check_Printed ("+0100" & LF, True, 60);
      Check_Printed ("-0330" & LF, True, -210);
      Check_Printed ("", False);
      Check_Printed ("CET" & LF, False);
      Check_Printed ("+9900" & LF, False);
      Check_Printed ("+0100" & LF, False, Code => 1);
      Assert
        (To_String (Sessions.Requests (1).Program) = "date"
         and then Sessions.Requests (1).Arguments.First_Element = "+%z"
         and then Sessions.Requests (1).Environment.First_Element
                  = "TZ=Europe/Zurich",
         "date is run with the zone");
   end The_Zones_Of_The_System_Are_Asked;

   procedure A_Real_Zone_Is_Known (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Files    : aliased System_Files.System_Files;
      Sessions : aliased System_Process.System_Process;
      Names    :
        Commands.Zone_Offsets.System_Zones (Files'Access, Sessions'Access);
      Known    : constant Boolean :=
        Ada.Directories.Exists ("/usr/share/zoneinfo/Asia/Kolkata");
      Got      : constant Offset_Options.Option :=
        Names.Offset_Of ("Asia/Kolkata");
   begin
      Assert (Got.Found = Known, "known when the system has it");
      Assert (not Known or else Got.Value = 330, "five hours and a half");
      Assert
        (not Names.Offset_Of ("Nowhere/At_All").Found, "one that is not");
   end A_Real_Zone_Is_Known;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Quota_Resets");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Each_Form_Is_Read'Access, "Each form is read");
      Register_Routine
        (T, Without_A_Zone_It_Is_Local_Time'Access,
         "Without a zone it is local time");
      Register_Routine
        (T, Over_Midnight'Access, "One after midnight is the next day's");
      Register_Routine
        (T, Over_New_Year'Access, "One after New Year is the next year's");
      Register_Routine
        (T, One_That_Has_Just_Passed_Is_None'Access,
         "One that has just passed is none");
      Register_Routine
        (T, What_Is_No_Time_Is_None'Access,
         "An unknown zone and what is no time are none");
      Register_Routine
        (T, The_Zones_Of_The_System_Are_Asked'Access,
         "The zones of the system are asked");
      Register_Routine
        (T, A_Real_Zone_Is_Known'Access, "A real zone is known");
   end Register_Tests;

end Synapse.Pipeline.Quota_Resets.Tests;
