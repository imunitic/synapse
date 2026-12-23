with AUnit.Assertions;

with Synapse.Adapters.Fake_Variables;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Brain.Projects.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A repository in Dir, with the remote when one is given.
   procedure Repo (Dir : Scratch; Name : String; Remote : String := "") is
   begin
      Init_Repo (Path (Dir, Name));
      if Remote /= "" then
         Git (Path (Dir, Name), "remote", "add", "origin", Remote);
      end if;
   end Repo;

   procedure A_Known_Repository_Is_Its_Prefix
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir, "home"));
      Synapse.Test_Vault.Put_Config
        (Dir, "synapse-projects.conf", "gadget=gd" & LF & "widget=wd" & LF);
      Repo (Dir, "checkout", "git@host:org/Widget.git");
      Assert
        (Of_Checkout (V, Path (Dir, "checkout")) = "wd",
         "by the remote, whatever the case");
      Assert
        (Of_Checkout (V, Path (Dir, "checkout/.git")) = "wd",
         "from a folder in it");
      Repo (Dir, "gadget");
      Assert
        (Of_Checkout (V, Path (Dir, "gadget")) = "gd",
         "by the folder without a remote");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Known_Repository_Is_Its_Prefix;

   procedure Another_Repository_Is_Its_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir, "home"));
      Repo (Dir, "checkout", "https://host/org/Gizmo.git");
      Assert (Known (V).Is_Empty, "no file, no projects");
      Assert
        (Of_Checkout (V, Path (Dir, "checkout")) = "gizmo",
         "the name in lower case");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Another_Repository_Is_Its_Name;

   procedure Outside_A_Repository_Is_General
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      V   : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      Assert (Of_Checkout (V, Path (Dir)) = General, "no repository");
      Assert
        (Of_Checkout (V, Path (Dir, "missing")) = General, "no such folder");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Outside_A_Repository_Is_General;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Projects");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Known_Repository_Is_Its_Prefix'Access,
         "A known repository is its prefix");
      Register_Routine
        (T, Another_Repository_Is_Its_Name'Access,
         "Another repository is its name");
      Register_Routine
        (T, Outside_A_Repository_Is_General'Access,
         "Outside a repository is general");
   end Register_Tests;

end Synapse.Brain.Projects.Tests;
