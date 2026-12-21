with AUnit;
with AUnit.Test_Cases;

--  The shipped schemas in their `.synapse` form check notes exactly as their
--  last YAML form did: the same verdict and message for every sample note,
--  and the same lint findings.

package Synapse.Core.Schema_Equivalence.Tests is

   type Test_Case is new AUnit.Test_Cases.Test_Case with null record;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String;

   overriding
   procedure Register_Tests (T : in out Test_Case);

end Synapse.Core.Schema_Equivalence.Tests;
