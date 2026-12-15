with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Commands.Dispatch;
with Synapse.Core.Code_Index;
with Synapse.Core.Command_Map;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;

package body Synapse.Commands.Show_Context.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Store renames Synapse.Adapters.Code_Index_Store;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Work (Dir : Scratch) return String is
     (Path (Dir, Synapse.Test_Repo.Work_Rel));

   function Sample return Core.Code_Index.Index is
      I : Core.Code_Index.Index;
      C : Core.Code_Index.Cluster;
      A : Core.Code_Index.Area;
   begin
      C.Key    := To_Unbounded_String ("src/core");
      C.Folder := To_Unbounded_String ("src/core");
      C.Name   := To_Unbounded_String ("The core");
      C.Area   := To_Unbounded_String ("src/core");
      C.Files.Append (To_Unbounded_String ("src/core/a.ext"));
      A.Key        := To_Unbounded_String ("src/core");
      A.Folder     := To_Unbounded_String ("src/core");
      A.Name       := To_Unbounded_String ("The core");
      A.File_Count := 1;
      A.Clusters.Append (To_Unbounded_String ("src/core"));
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (C);
      I.Areas.Append (A);
      return I;
   end Sample;

   procedure It_Prints_The_Area_Map_And_The_Command_Map
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      I   : constant Core.Code_Index.Index := Sample;
   begin
      Synapse.Test_Repo.Use_Work (F, Dir);
      Store.Write (Work (Dir), I, "2026-12-15 09:00");
      Assert (Run (Env (F), Args) = 0, "success: " & F.Console.Err_Text);
      declare
         Shown : constant String := F.Console.Out_Text;
      begin
         Assert
           (Shown =
            Core.Code_Index.Render_Area_Map (I) & LF
            & Core.Command_Map.Render,
            "the area map, then the command map: " & Shown);
         Assert
           (Ada.Strings.Fixed.Index
              (Shown, "Code index for widget@main (1 areas, 1 clusters):") =
            1,
            "the area heading first");
         Assert
           (Ada.Strings.Fixed.Index
              (Shown, "- The core -- src/core/ | 1 cluster, 1 file") > 0,
            "with its area");
         Assert
           (Ada.Strings.Fixed.Index
              (Shown, "`synapse index show <area>` lists its sub-areas") > 0,
            "and the closing line");
         Assert
           (Ada.Strings.Fixed.Index (Shown, "Synapse graph") = 0,
            "and no graph directory");
         Assert (Shown = Text (I), "it is exactly Text");
      end;
      Assert (F.Console.Err_Text = "", "nothing on standard error");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end It_Prints_The_Area_Map_And_The_Command_Map;

   procedure A_Checkout_With_No_Index_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Repo.Use_Work (F, Dir);
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert (F.Console.Out_Text = "", "nothing on standard output");
      Assert
        (F.Console.Err_Text =
         "No code index yet; synapse index refresh builds one." & LF,
         "and why: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Checkout_With_No_Index_Says_So;

   procedure An_Unreadable_Index_Is_Named (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Repo.Use_Work (F, Dir);
      Store.Write (Work (Dir), Sample, "2026-12-15 09:00");
      Adapters.File_Bytes.Write (Store.Path (Work (Dir)), "{""version"": 2}");
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert (F.Console.Out_Text = "", "nothing on standard output");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "synapse-context: unreadable code index (") =
         1,
         "and why: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Unreadable_Index_Is_Named;

   procedure Every_Command_Map_Entry_Runs_A_Subcommand
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Dispatch.Run_Access;
   begin
      for I in Core.Command_Map.Entry_Index loop
         Assert
           (Dispatch.Find (Core.Command_Map.Sub_Of (I)) /= null,
            "in the dispatch table: " & Core.Command_Map.Sub_Of (I));
      end loop;
   end Every_Command_Map_Entry_Runs_A_Subcommand;

   procedure Arguments_Print_Usage_And_Help_Succeeds
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Assert (Run (Env (F), Args ("--help")) = 0, "help succeeds");
      Assert (Run (Env (F), Args ("-h")) = 0, "-h too");
      Assert (Run (Env (F), Args ("extra")) = 2, "anything else is usage");
      Assert (F.Console.Out_Text = "", "nothing on standard output");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "usage: synapse context") =
         1,
         "the usage");
   end Arguments_Print_Usage_And_Help_Succeeds;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Show_Context");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Prints_The_Area_Map_And_The_Command_Map'Access,
         "It prints the area map and the command map");
      Register_Routine
        (T, A_Checkout_With_No_Index_Says_So'Access,
         "A checkout with no index says so");
      Register_Routine
        (T, An_Unreadable_Index_Is_Named'Access,
         "An unreadable index is named");
      Register_Routine
        (T, Every_Command_Map_Entry_Runs_A_Subcommand'Access,
         "Every command map entry runs a subcommand");
      Register_Routine
        (T, Arguments_Print_Usage_And_Help_Succeeds'Access,
         "Arguments print usage and help succeeds");
   end Register_Tests;

end Synapse.Commands.Show_Context.Tests;
