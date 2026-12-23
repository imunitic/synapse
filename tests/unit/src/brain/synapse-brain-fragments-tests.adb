with AUnit.Assertions;

package body Synapse.Brain.Fragments.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Check (Text, Expected : String) is
   begin
      Assert (Why_Not (Text) = Expected, "got: " & Why_Not (Text));
   end Check;

   procedure A_Short_Plain_Text_Will_Do (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("Run the linter first." & Character'Val (10) & "Then push.", "");
      Check ("a" & Character'Val (9) & "b", "");
      Check ("Muniti" & Character'Val (16#C4#) & Character'Val (16#87#), "");
      Check ([1 .. 600 => 'x'], "");
   end A_Short_Plain_Text_Will_Do;

   procedure A_Text_That_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("", "it is empty");
      Check (" " & Character'Val (10), "it is empty");
      Check ([1 .. 601 => 'x'], "it has 601 bytes, more than 600");
      Check ("caf" & Character'Val (16#E9#), "it is not UTF-8");
      Check ("a" & Character'Val (27) & "[1m", "it holds a control character");
      Check ("a" & Character'Val (127), "it holds a control character");
      Check ("Log in with password=made-up.", "it holds a secret");
   end A_Text_That_Is_Refused;

   procedure A_Episode_As_Source (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Origin, Id : Unbounded_String;
   begin
      Assert (Is_Episode (Episode_Source ("claude", "0a-1")), "an episode");
      Assert (Is_Episode (Episode_Source ("mail", "7")), "of any origin");
      Take_Episode (Episode_Source ("mail", "7:8"), Origin, Id);
      Assert (Origin = "mail" and then Id = "7:8", "and back");
      Assert (not Is_Episode (""), "nothing");
      Assert (not Is_Episode ("notes/episode claude:1.md"), "a note");
      Assert (not Is_Episode ("episode notes.md"), "a note about episodes");
   end A_Episode_As_Source;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Fragments");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Short_Plain_Text_Will_Do'Access, "A short plain text will do");
      Register_Routine
        (T, A_Text_That_Is_Refused'Access, "A text that is refused");
      Register_Routine
        (T, A_Episode_As_Source'Access, "An episode as source");
   end Register_Tests;

end Synapse.Brain.Fragments.Tests;
