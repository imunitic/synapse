with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Registry_Contract;

package body Synapse.Pipeline.Retrying_Registry.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type Registry_Store.Hold_Result;
   use type Fake_Registry.Operation;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  What was waited and what was said, since the last Reset.
   Waited : Natural := 0;
   Total  : Duration := 0.0;
   Longest : Duration := 0.0;
   Said   : Unbounded_String;
   Said_Count : Natural := 0;

   procedure Reset is
   begin
      Waited := 0;
      Total := 0.0;
      Longest := 0.0;
      Said := Null_Unbounded_String;
      Said_Count := 0;
   end Reset;

   procedure Wait (Seconds : Duration) is
   begin
      Waited := Waited + 1;
      Total := Total + Seconds;
      Longest := Seconds;
   end Wait;

   procedure Say (Message : String) is
   begin
      Said_Count := Said_Count + 1;
      Said := To_Unbounded_String (Message);
   end Say;

   procedure It_Meets_The_Contract (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Registry_Contract.Check (R, "x");
      Assert
        (Said_Count = 1 and then Index (Said, "execution x-b") > 0,
         "the writes the contract makes to an execution that was never made "
         & "are the only ones given up, and are said once: "
         & To_String (Said));
   end It_Meets_The_Contract;

   procedure Holding_Is_Passed_On_And_Not_Retried
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);

      procedure Other_Holds is
      begin
         Inner.Set_Holder ("x", Registry_Store.Yes);
      end Other_Holds;

      procedure Other_Lets_Go is
      begin
         Inner.Set_Holder ("x", Registry_Store.No);
      end Other_Lets_Go;
   begin
      Reset;
      Registry_Contract.Check_Holding
        (R, "x", Other_Holds'Access, Other_Lets_Go'Access);
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Set_Holder ("a", Registry_Store.Yes);
      Inner.Attempts (Fake_Registry.Hold_Op) := 0;
      Assert (R.Hold ("a") = Registry_Store.Taken, "it is taken");
      Assert
        (Inner.Attempts (Fake_Registry.Hold_Op) = 1,
         "which is an answer and is not tried again");
      Assert
        (Waited = 0 and then Said_Count = 0, "nor waited for or warned of");
   end Holding_Is_Passed_On_And_Not_Retried;

   procedure A_Write_That_Fails_Briefly_Is_Tried_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Replace_Op, Times => 2);
      Assert (R.Replace_Summary ("a", "ok"), "it gets through");
      Assert
        (Inner.Attempts (Fake_Registry.Replace_Op) = 3,
         "on the third attempt");
      Assert
        (Waited = 2 and then Total = 0.030 and then Longest = 0.020,
         "after waiting 10 ms and then 20 ms");
      Assert (Said_Count = 0, "and nothing is said");
   end A_Write_That_Fails_Briefly_Is_Tried_Again;

   procedure An_Output_That_Fails_Once_Is_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Output_Op, Times => 1);
      Assert (R.Write_Output ("a", "1-S-1.json", "o"), "it gets through");
      Assert
        (Inner.Attempts (Fake_Registry.Output_Op) = 2,
         "on the second attempt");
      Assert
        (R.Read_Output ("a", "1-S-1.json").Found,
         "and is read back through the wrapper");
      Assert (Said_Count = 0, "and nothing is said");
   end An_Output_That_Fails_Once_Is_Written;

   procedure A_Name_Write_That_Fails_Once_Is_Tried_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Name_Op, Times => 1);
      Assert (R.Replace_Name ("a", "Fix login"), "it gets through");
      Assert
        (Inner.Attempts (Fake_Registry.Name_Op) = 2,
         "on the second attempt");
      Assert
        (R.Read_Name ("a").Found
         and then To_String (R.Read_Name ("a").Value) = "Fix login",
         "and is read back through the wrapper");
      Assert (Said_Count = 0, "and nothing is said");
   end A_Name_Write_That_Fails_Once_Is_Tried_Again;

   procedure A_Reply_Write_That_Fails_Once_Is_Tried_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Reply_Op, Times => 1);
      Assert (R.Replace_Reply ("a", "{}"), "it gets through");
      Assert
        (Inner.Attempts (Fake_Registry.Reply_Op) = 2,
         "on the second attempt");
      Assert
        (R.Read_Reply ("a").Found
         and then To_String (R.Read_Reply ("a").Value) = "{}",
         "and is read back through the wrapper");
      Assert (Said_Count = 0, "and nothing is said");
   end A_Reply_Write_That_Fails_Once_Is_Tried_Again;

   procedure A_Pause_Write_That_Fails_Once_Is_Tried_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Pause_Op, Times => 1);
      Assert (R.Replace_Pause ("a", "{}"), "it gets through");
      Assert
        (Inner.Attempts (Fake_Registry.Pause_Op) = 2,
         "on the second attempt");
      Assert
        (R.Read_Pause ("a").Found
         and then To_String (R.Read_Pause ("a").Value) = "{}",
         "and is read back through the wrapper");
      Inner.Fail (Fake_Registry.Pause_Op, Times => 1);
      Assert (R.Remove_Pause ("a"), "its removal gets through as well");
      Assert (not R.Read_Pause ("a").Found, "and it is gone");
      Assert (Said_Count = 0, "and nothing is said");
   end A_Pause_Write_That_Fails_Once_Is_Tried_Again;

   procedure A_Write_That_Keeps_Failing_Is_Given_Up_With_One_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Append_Op);
      Assert (not R.Append_Event ("a", "e"), "the write fails");
      Assert
        (Inner.Attempts (Fake_Registry.Append_Op) = Attempts,
         "after every attempt");
      Assert
        (Waited = Attempts - 1 and then Total = 0.150 and then Longest = 0.080,
         "waiting 10, 20, 40 and 80 ms between them");
      Assert
        (Said_Count = 1
         and then Index (Said, "execution a") > 0
         and then Index (Said, "an event") > 0,
         "and it is said once: " & To_String (Said));
      Assert (not R.Append_Event ("a", "f"), "the next write fails too");
      Assert
        (Inner.Attempts (Fake_Registry.Append_Op) = 2 * Attempts,
         "with attempts of its own");
      Assert (Said_Count = 1, "and nothing more is said for that execution");
      Assert (R.Create ("b") = Registry_Store.Created, "another one");
      Assert (not R.Append_Event ("b", "e"), "fails as well");
      Assert (Said_Count = 2, "and it is said for that one");
   end A_Write_That_Keeps_Failing_Is_Given_Up_With_One_Warning;

   procedure A_Failure_That_Passes_Does_Not_End_The_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Inner.Fail (Fake_Registry.Transcript_Op);
      Assert
        (not R.Write_Transcript ("a", "S-1", "t"), "a write is given up");
      Inner.Mend (Fake_Registry.Transcript_Op);
      Assert
        (R.Write_Transcript ("a", "S-2", "t"),
         "the disk comes back and the next write is kept");
      Assert (Natural (R.Transcript_Names ("a").Length) = 1, "only that one");
   end A_Failure_That_Passes_Does_Not_End_The_Record;

   procedure A_Taken_Id_Is_Not_Tried_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Inner : aliased Fake_Registry.Fake_Registry;
      R     : Retrying_Registry (Inner'Access, Wait'Access, Say'Access);
   begin
      Reset;
      Assert (R.Create ("a") = Registry_Store.Created, "made");
      Assert
        (R.Create ("a") = Registry_Store.Already_Exists,
         "a second create finds it taken");
      Assert
        (Inner.Attempts (Fake_Registry.Create_Op) = 2
         and then Waited = 0 and then Said_Count = 0,
         "once, with no wait and no warning");
      Inner.Fail (Fake_Registry.Create_Op, Times => 2);
      Assert
        (R.Create ("b") = Registry_Store.Created
         and then Inner.Attempts (Fake_Registry.Create_Op) = 5,
         "a create that fails is tried again");
      Inner.Fail (Fake_Registry.Create_Op);
      Assert
        (R.Create ("c") = Registry_Store.Failed and then Said_Count = 1,
         "and given up, with a warning");
   end A_Taken_Id_Is_Not_Tried_Again;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Retrying_Registry");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Meets_The_Contract'Access, "It meets the registry contract");
      Register_Routine
        (T, Holding_Is_Passed_On_And_Not_Retried'Access,
         "Holding is passed on and not retried");
      Register_Routine
        (T, A_Write_That_Fails_Briefly_Is_Tried_Again'Access,
         "A write that fails briefly is tried again");
      Register_Routine
        (T, An_Output_That_Fails_Once_Is_Written'Access,
         "An output that fails once is written");
      Register_Routine
        (T, A_Name_Write_That_Fails_Once_Is_Tried_Again'Access,
         "A name write that fails once is tried again");
      Register_Routine
        (T, A_Reply_Write_That_Fails_Once_Is_Tried_Again'Access,
         "A reply write that fails once is tried again");
      Register_Routine
        (T, A_Pause_Write_That_Fails_Once_Is_Tried_Again'Access,
         "A write of a request to pause that fails once is tried again");
      Register_Routine
        (T, A_Write_That_Keeps_Failing_Is_Given_Up_With_One_Warning'Access,
         "A write that keeps failing is given up with one warning");
      Register_Routine
        (T, A_Failure_That_Passes_Does_Not_End_The_Record'Access,
         "A failure that passes does not end the record");
      Register_Routine
        (T, A_Taken_Id_Is_Not_Tried_Again'Access,
         "A taken id is not tried again");
   end Register_Tests;

end Synapse.Pipeline.Retrying_Registry.Tests;
