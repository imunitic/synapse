with AUnit.Assertions;

package body Synapse.Harness.Opencode.Efforts.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Item : constant Rules := (null record);

   procedure Opencode_Takes_Any_Variant_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Is_Offered ("high"), "high");
      Assert (Item.Is_Offered ("Thinking"), "Thinking");
      Assert (Item.Is_Offered ("extreme"), "extreme");
      Assert (Item.Is_Offered ("v1.2_fast-mode"), "dot, underscore, dash");
      Assert (Item.Is_Offered ([1 .. 64 => 'a']), "64 characters");
      Assert (Item.Names = "", "no list");
   end Opencode_Takes_Any_Variant_Name;

   procedure Opencode_Refuses_A_Malformed_Name (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (not Item.Is_Offered (""), "empty");
      Assert (not Item.Is_Offered ("-high"), "a leading dash");
      Assert (not Item.Is_Offered ("high#low"), "a #");
      Assert (not Item.Is_Offered (".high"), "a leading dot");
      Assert (not Item.Is_Offered ("hi gh"), "a space");
      Assert (not Item.Is_Offered ([1 .. 65 => 'a']), "65 characters");
      Assert
        (not Item.Is_Offered ("h" & Character'Val (233)),
         "a Latin-1 letter");
   end Opencode_Refuses_A_Malformed_Name;

   procedure How_An_Effort_Is_Passed_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Normalized ("Thinking") = "Thinking", "as written");
      Assert
        (Item.Model_Need = "OpenCode takes the variant as part of the model",
         Item.Model_Need);
   end How_An_Effort_Is_Passed_On;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Efforts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Opencode_Takes_Any_Variant_Name'Access,
         "OpenCode takes any variant name");
      Register_Routine
        (T, Opencode_Refuses_A_Malformed_Name'Access,
         "OpenCode refuses an empty name, a leading dash and a #");
      Register_Routine
        (T, How_An_Effort_Is_Passed_On'Access,
         "how an effort is passed on");
   end Register_Tests;

end Synapse.Harness.Opencode.Efforts.Tests;
