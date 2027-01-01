with AUnit.Assertions;

with Synapse.Test_Activities;

package body Synapse.Pipeline.Last_Actions.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Activities;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure An_Empty_Transcript_Has_No_Action
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Expect_Action (Harnesses.Claude, "", "", "an empty transcript");
   end An_Empty_Transcript_Has_No_Action;

   procedure An_Action_Is_One_Short_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Harnesses;
      Long : constant String := [1 .. 80 => 'x'];
      Got  : constant String :=
        Of_Transcript
          (Claude,
           Claude_Tool ("Bash", "{""command"":""echo " & Long & """}"));
   begin
      Assert
        (Got'Length = Most
         and then Got (Got'Last - 2 .. Got'Last) = "..."
         and then Got (Got'First .. Got'First + 12) = "running echo ",
         "a long action is cut to" & Integer'Image (Most) & ": " & Got);
      Expect_Action
        (Claude,
         Claude_Tool ("Bash", "{""command"":""cd w &&\nmake""}"),
         "running cd w && make", "a command on two lines reads on one");
      Expect_Action
        (Claude,
         Claude_Tool ("Read", "{""file_path"":""/w/c.md""}")
         & "{""type"":""assistant"",""message"":{""content"":[{""type"":",
         "reading /w/c.md", "a line still being written is ignored");
   end An_Action_Is_One_Short_Line;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Last_Actions");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Empty_Transcript_Has_No_Action'Access,
         "An empty transcript has no action");
      Register_Routine
        (T, An_Action_Is_One_Short_Line'Access, "An action is one short line");
   end Register_Tests;

end Synapse.Pipeline.Last_Actions.Tests;
