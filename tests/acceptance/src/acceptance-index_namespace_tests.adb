with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Acceptance.Fixtures;

package body Acceptance.Index_Namespace_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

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

   --  A committed repository whose namespace holds the fixture's index and
   --  stamp, the stamp naming the repository as its root. Returns the
   --  namespace.
   function Seed_Own (F : in out Fixture) return String is
   begin
      Make_Repo (F, "ssh://git@example.invalid/x/repo.git");
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
      Unset_Env (F, "SYNAPSE_VAULT_DIR");
      declare
         Ns : constant String := Repo_Name (F);
      begin
         Write_Code_Index
           (F, Work (F), Ns, "src", "Foo concept", "src/foo.aa");
         return Ns;
      end;
   end Seed_Own;

   procedure Refresh_With_A_Namespace_Refreshes_Its_Checkout
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F  : Fixture;
      Ns : constant String := Seed_Own (F);
   begin
      --  A new commit, so the index is behind.
      Write_Repo_File (F, "src/bar.aa", "let bar = 1" & ASCII.LF);
      Commit_All (F, "bar");
      declare
         Head : constant String := Git_Output (F, "rev-parse", "HEAD");
         R    : constant Result :=
           Run (F, Synapse_Fake_Bin,
                Args ("index", "refresh", "--namespace", Ns), Root (F));
      begin
         Assert_Exit (R, 0, "index refresh --namespace");
         Assert_Contains
           (Read_File (Work (F) & "/_code_index.json"),
            """head"":""" & Head & """", "the index at the new head");
         Assert_Contains
           (Read_File (Work (F) & "/_code_index.json"), "src/bar.aa",
            "the new file indexed");
      end;
   end Refresh_With_A_Namespace_Refreshes_Its_Checkout;

   procedure Refresh_With_A_Namespace_Fails_When_Its_Checkout_Is_Gone
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F        : Fixture;
      Ns       : constant String := Seed_Own (F);
      Work_Dir : constant String := Work (F);
   begin
      Delete_Tree (Repo (F));
      declare
         R : constant Result :=
           Run (F, Synapse_Fake_Bin,
                Args ("index", "refresh", "--namespace", Ns), Root (F));
      begin
         Assert_Exit (R, 1, "no checkout to refresh");
         Assert_Contains
           (Both (R), "no checkout of " & Ns, "names the namespace");
         Assert_Contains
           (Both (R), "index refresh --repo", "names the way out");
         Assert (Exists (Work_Dir & "/_code_index.json"), "index kept");
      end;
   end Refresh_With_A_Namespace_Fails_When_Its_Checkout_Is_Gone;

   procedure Refresh_With_Repo_And_Namespace_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Unset_Env (F, "SYNAPSE_VAULT_DIR");
      Assert_Exit
        (Run_Fake
           (F, "index", "refresh", "--repo", Repo (F), "--namespace", Other),
         2, "--repo and --namespace together");
   end Refresh_With_Repo_And_Namespace_Is_A_Usage_Error;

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
        (T, Refresh_With_A_Namespace_Refreshes_Its_Checkout'Access,
         "index refresh --namespace refreshes the checkout its index names");
      Register_Routine
        (T, Refresh_With_A_Namespace_Fails_When_Its_Checkout_Is_Gone'Access,
         "index refresh --namespace fails when its checkout is gone");
      Register_Routine
        (T, Refresh_With_Repo_And_Namespace_Is_A_Usage_Error'Access,
         "index refresh with --repo and --namespace is a usage error");
   end Register_Tests;

end Acceptance.Index_Namespace_Tests;
