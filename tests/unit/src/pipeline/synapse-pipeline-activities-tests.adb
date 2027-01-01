with AUnit.Assertions;

with Synapse.Test_Activities;

package body Synapse.Pipeline.Activities.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Activities;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure A_Cut_Line_Is_Read_Once_Whole (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Call  : constant String := Claude_Runs ("toolu_01", "just test");
      Whole : constant String := Call & Claude_Result ("toolu_01", "ok");
      Seen  : Tracker (Harnesses.Claude);
      Bytes : Tracker (Harnesses.Claude);
   begin
      Seen.Take (Call (Call'First .. Call'First + 99));
      Expect_Lines (Seen, 0, "half a line is no line");
      Expect_Open (Seen, "", "half a line opens nothing");
      Seen.Take ("");
      Seen.Take (Call (Call'First + 100 .. Call'Last - 1));
      Expect_Lines (Seen, 0, "a line ends with its line break");
      Seen.Take (LF & "" & LF & "not JSON" & LF);
      Expect_Open (Seen, "running just test", "the line has come whole");
      Expect_Lines (Seen, 2, "a blank line does not count, other text does");

      for C of Whole loop
         Bytes.Take ("" & C);
      end loop;
      Expect_Lines (Bytes, 2, "one character at a time");
      Expect_Open (Bytes, "", "the result has closed the call");
   end A_Cut_Line_Is_Read_Once_Whole;

   procedure Calls_Are_Numbered (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : Tracker (Harnesses.Codex);

      procedure Take (Event, Id : String) is
      begin
         Seen.Take
           ("{""type"":""item." & Event & """,""item"":{""id"":""" & Id
            & """,""type"":""command_execution"",""command"":""ls""}}"
            & ASCII.LF);
      end Take;

      procedure Expect (Calls, Open : Natural; What : String) is
      begin
         Assert
           (Seen.Calls = Calls and then Seen.Open_Number = Open,
            What & ":" & Seen.Calls'Image & " calls, open is"
            & Seen.Open_Number'Image);
      end Expect;
   begin
      Expect (0, 0, "at the start");
      Take ("started", "a");
      Take ("started", "b");
      Expect (2, 1, "two open, the first is the oldest");
      Take ("completed", "a");
      Expect (2, 2, "the second is the oldest now");
      Take ("completed", "b");
      Expect (2, 0, "none is open");
      Take ("started", "a");
      Expect (3, 3, "a new call has a new number");
   end Calls_Are_Numbered;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Activities");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Cut_Line_Is_Read_Once_Whole'Access,
         "A cut line is read once whole");
      Register_Routine
        (T, Calls_Are_Numbered'Access,
         "Calls are numbered in the order they begin");
   end Register_Tests;

end Synapse.Pipeline.Activities.Tests;
