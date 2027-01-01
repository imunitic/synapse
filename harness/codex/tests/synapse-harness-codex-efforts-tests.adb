with AUnit.Assertions;

package body Synapse.Harness.Codex.Efforts.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Item : constant Rules := (null record);

   procedure Codex_Offers_Its_Efforts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Is_Offered ("minimal"), "minimal");
      Assert (Item.Is_Offered ("xhigh"), "xhigh");
      Assert (Item.Is_Offered ("max"), "max");
      Assert (Item.Is_Offered ("ultra"), "ultra");
      Assert (Item.Is_Offered ("Ultra"), "Ultra");
      Assert
        (Item.Names
         = "none, minimal, low, medium, high, xhigh, max, ultra, persistent",
         Item.Names);
   end Codex_Offers_Its_Efforts;

   procedure Codex_Refuses_An_Unknown_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (not Item.Is_Offered ("extreme"), "extreme");
      Assert (not Item.Is_Offered (""), "empty");
   end Codex_Refuses_An_Unknown_Name;

   procedure How_An_Effort_Is_Passed_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Item.Normalized ("XHigh") = "xhigh", "lowered");
      Assert (Item.Model_Need = "", "no model is needed");
   end How_An_Effort_Is_Passed_On;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Efforts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Codex_Offers_Its_Efforts'Access,
         "Codex offers minimal, xhigh, max and ultra");
      Register_Routine
        (T, Codex_Refuses_An_Unknown_Name'Access,
         "Codex refuses an unknown name such as extreme");
      Register_Routine
        (T, How_An_Effort_Is_Passed_On'Access,
         "how an effort is passed on");
   end Register_Tests;

end Synapse.Harness.Codex.Efforts.Tests;
