with AUnit;
with AUnit.Test_Cases;

--  `synapse index refresh` in a scratch repository, without the description
--  layer: the index file it writes, and the read forms over it.
package Acceptance.Index_Refresh_Tests is

   type Test_Case is new AUnit.Test_Cases.Test_Case with null record;

   overriding function Name (T : Test_Case) return AUnit.Message_String;

   overriding procedure Register_Tests (T : in out Test_Case);

end Acceptance.Index_Refresh_Tests;
