with Ada.Strings.Unbounded;

with Acceptance.Fixtures;

package body Acceptance.Index_Namespace_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Other : constant String := "other-repo@main";

   --  Another namespace's code index, with one path in one cluster. No vault
   --  is configured and the repository is never made a git repository.
   procedure Seed_Other (F : in out Fixture) is
   begin
      Write_Code_Index
        (F, Home (F) & "/.cache/synapse/work/" & Other, Other, "src",
         "Foo concept", "src/Foo.java");
      Unset_Env (F, "SYNAPSE_VAULT_DIR");
   end Seed_Other;

   procedure Lookup_Reads_Another_Checkouts_Index (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Seed_Other (F);
      declare
         R : constant Result :=
           Run_Fake
             (F, "index", "lookup", "src/Foo.java", "--namespace", Other);
      begin
         Assert_Exit (R, 0, "index lookup");
         Assert_Contains (To_String (R.Output), "Foo concept", "the cluster");
      end;
   end Lookup_Reads_Another_Checkouts_Index;

   procedure Map_Reads_The_Same_Index (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Seed_Other (F);
      declare
         R : constant Result :=
           Run_Fake (F, "index", "map", "--namespace", Other);
      begin
         Assert_Exit (R, 0, "index map");
         Assert_Contains (To_String (R.Output), Other, "the namespace");
         Assert_Contains (To_String (R.Output), "Foo concept", "the cluster");
      end;
   end Map_Reads_The_Same_Index;

   procedure Refresh_With_A_Namespace_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Unset_Env (F, "SYNAPSE_VAULT_DIR");
      Assert_Exit
        (Run_Fake (F, "index", "refresh", "--namespace", Other), 2,
         "--namespace is read-only");
   end Refresh_With_A_Namespace_Is_A_Usage_Error;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance: index --namespace");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Lookup_Reads_Another_Checkouts_Index'Access,
         "index lookup --namespace reads another checkout's index");
      Register_Routine
        (T, Map_Reads_The_Same_Index'Access,
         "index map --namespace reads the same other index");
      Register_Routine
        (T, Refresh_With_A_Namespace_Is_A_Usage_Error'Access,
         "index refresh --namespace is a usage error");
   end Register_Tests;

end Acceptance.Index_Namespace_Tests;
