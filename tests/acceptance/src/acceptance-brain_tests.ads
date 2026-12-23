with AUnit;
with AUnit.Test_Cases;

--  One brain for all three harnesses: the built programs share a vault and a
--  work directory, and the hooks get the sample payloads of each harness.
package Acceptance.Brain_Tests is

   type Test_Case is new AUnit.Test_Cases.Test_Case with null record;

   overriding function Name (T : Test_Case) return AUnit.Message_String;

   overriding procedure Register_Tests (T : in out Test_Case);

end Acceptance.Brain_Tests;
