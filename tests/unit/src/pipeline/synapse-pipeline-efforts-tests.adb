with AUnit.Assertions;

package body Synapse.Pipeline.Efforts.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Harnesses;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Each_Harness_Is_Asked_For_Its_Own (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Is_Offered (Codex, "ultra") and then not Is_Offered (Claude, "ultra")
         and then Is_Offered (Opencode, "extreme"),
         "what is offered");
      Assert
        (Names (Claude) = "low, medium, high, xhigh, max"
         and then Names (Opencode) = "",
         "the names");
      Assert
        (Normalized (Claude, "High") = "high"
         and then Normalized (Opencode, "High") = "High",
         "as it is passed on");
      Assert
        (Model_Need (Claude) = "" and then Model_Need (Codex) = ""
         and then Model_Need (Opencode) /= "",
         "which needs a model");
   end Each_Harness_Is_Asked_For_Its_Own;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Efforts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Harness_Is_Asked_For_Its_Own'Access,
         "each harness is asked for its own efforts");
   end Register_Tests;

end Synapse.Pipeline.Efforts.Tests;
