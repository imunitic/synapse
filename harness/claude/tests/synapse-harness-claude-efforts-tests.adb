with AUnit.Assertions;

package body Synapse.Harness.Claude.Efforts.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Item : constant Rules := (null record);

   procedure Claude_Offers_Its_Five_Efforts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Is_Offered ("low"), "low");
      Assert (Item.Is_Offered ("medium"), "medium");
      Assert (Item.Is_Offered ("high"), "high");
      Assert (Item.Is_Offered ("xhigh"), "xhigh");
      Assert (Item.Is_Offered ("max"), "max");
      Assert (Item.Is_Offered ("High"), "High");
      Assert (Item.Is_Offered ("XHIGH"), "XHIGH");
      Assert
        (Item.Names = "low, medium, high, xhigh, max", Item.Names);
   end Claude_Offers_Its_Five_Efforts;

   procedure Claude_Refuses_Minimal (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (not Item.Is_Offered ("minimal"), "minimal");
      Assert (not Item.Is_Offered (""), "empty");
      Assert (not Item.Is_Offered ("high "), "a trailing space");
   end Claude_Refuses_Minimal;

   procedure How_An_Effort_Is_Passed_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Normalized ("High") = "high", "lowered");
      Assert (Item.Model_Need = "", "no model is needed");
   end How_An_Effort_Is_Passed_On;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Efforts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Claude_Offers_Its_Five_Efforts'Access,
         "Claude offers its five efforts, in any case");
      Register_Routine
        (T, Claude_Refuses_Minimal'Access, "Claude refuses minimal");
      Register_Routine
        (T, How_An_Effort_Is_Passed_On'Access,
         "how an effort is passed on");
   end Register_Tests;

end Synapse.Harness.Claude.Efforts.Tests;
