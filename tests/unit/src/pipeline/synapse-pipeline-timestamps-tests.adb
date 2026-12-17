with AUnit.Assertions;

package body Synapse.Pipeline.Timestamps.Tests is

   use AUnit.Assertions;
   use type Ada.Calendar.Time;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The time Text says, which has to be one.
   function Read (Text : String) return Ada.Calendar.Time is
      Got : constant Time_Options.Option := Time_Of (Text);
   begin
      Assert (Got.Found, "a time: " & Text);
      return Got.Value;
   end Read;

   procedure Times_Are_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Noon : constant Ada.Calendar.Time := Read ("2026-12-17T12:00:00Z");
   begin
      Assert (Read ("2026-12-17T13:00:00+01:00") = Noon, "an offset");
      Assert (Read ("2026-12-17T06:30:00-05:30") = Noon, "one to the west");
      Assert
        (Read ("2026-12-18T00:00:05+00:00") - Noon = 43_205.0,
         "half a day later");
   end Times_Are_Read;

   procedure What_Is_No_Time_Is_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Text : String) is
      begin
         Assert (not Time_Of (Text).Found, "no time: '" & Text & "'");
      end Check;
   begin
      Check ("");
      Check ("2026-12-17");
      Check ("2026-12-17T12:00:00");
      Check ("2026-12-17 12:00:00Z");
      Check ("2026-12-17T12:00:00*01:00");
      Check ("2026-13-17T12:00:00Z");
      Check ("2026-02-30T12:00:00Z");
      Check ("2026-12-17T25:00:00+01:00");
      Check ("2026-12-17T12:00:00+01:00 ");
   end What_Is_No_Time_Is_None;

   procedure A_Written_Time_Is_Read_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Winter : constant Ada.Calendar.Time := Read ("2026-12-17T12:34:56Z");
      Summer : constant Ada.Calendar.Time := Read ("2026-07-01T23:59:59Z");
   begin
      Assert (Read (Image (Winter)) = Winter, "winter: " & Image (Winter));
      Assert (Read (Image (Summer)) = Summer, "summer: " & Image (Summer));
   end A_Written_Time_Is_Read_Back;

   procedure Lengths_Are_Written (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Time : Duration; Expected : String) is
      begin
         Assert
           (Length_Of (Time) = Expected,
            "expected " & Expected & ": " & Length_Of (Time));
      end Check;
   begin
      Check (-5.0, "0m00s");
      Check (0.0, "0m00s");
      Check (59.9, "0m59s");
      Check (750.0, "12m30s");
      Check (3_900.0, "1h05m");
      Check (86_399.0, "23h59m");
      Check (183_600.0, "2d03h");
   end Lengths_Are_Written;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Timestamps");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Times_Are_Read'Access, "Times are read with their offset");
      Register_Routine
        (T, What_Is_No_Time_Is_None'Access, "What is no time is none");
      Register_Routine
        (T, A_Written_Time_Is_Read_Back'Access,
         "A written time is read back");
      Register_Routine
        (T, Lengths_Are_Written'Access, "Lengths are written");
   end Register_Tests;

end Synapse.Pipeline.Timestamps.Tests;
