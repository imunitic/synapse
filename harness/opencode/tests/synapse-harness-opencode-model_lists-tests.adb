with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Harness.Opencode.Model_Lists.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Names_And_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item : Lister;
   begin
      Assert (Item.Claims ("provider/model"), "a model of a provider");
      Assert (not Item.Claims ("model"), "a bare name");
      Assert
        (Natural (Item.Arguments.Length) = 1
         and then To_String (Item.Arguments.Element (1)) = "models",
         "the command");
   end Names_And_Command;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Model_Lists");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Names_And_Command'Access, "Its model names and the command");
   end Register_Tests;

end Synapse.Harness.Opencode.Model_Lists.Tests;
