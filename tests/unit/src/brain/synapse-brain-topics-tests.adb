with AUnit.Assertions;

package body Synapse.Brain.Topics.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Typing_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Is_Similar ("synapse", "synpase"), "two changed places");
      Assert (Is_Similar ("synapse", "synapes"), "also at the end");
      Assert (Is_Similar ("synapse", "Synaps"), "one is missing");
      Assert (Is_Similar ("synapse", "synappse"), "one too much");
      Assert (Is_Similar ("synapse", "synopse"), "another one");
      Assert (Is_Similar ("synapse", "SYNAPSE"), "the same");
      Assert (not Is_Similar ("synapse", "syntax"), "another name");
      Assert (not Is_Similar ("tax 2025", "tax 1926"), "two others");
      Assert (not Is_Similar ("abc", "abd"), "too short to tell");
      Assert (not Is_Similar ("", ""), "nothing");
   end Typing_Errors;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Topics");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Typing_Errors'Access, "Names that differ by a typing error");
   end Register_Tests;

end Synapse.Brain.Topics.Tests;
