with AUnit;
with AUnit.Test_Cases;

--  Every shipped check, lint and view, held to the JsonLogic rule it was
--  before it was written as patterns: both forms run over the same notes.

package Synapse.Core.Patterns.Shipped_Tests is

   type Test_Case is new AUnit.Test_Cases.Test_Case with null record;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String;

   overriding
   procedure Register_Tests (T : in out Test_Case);

end Synapse.Core.Patterns.Shipped_Tests;
