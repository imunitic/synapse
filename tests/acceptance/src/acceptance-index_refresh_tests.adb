with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Acceptance.Fixtures;
with Synapse.Core.Text_Lists;

package body Acceptance.Index_Refresh_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   package Sets renames Synapse.Core.Text_Lists.Sets;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A repository of two folders, each over the size at which a folder
   --  stands as its own cluster, committed (Make_Repo adds `src/foo.aa` and
   --  commits everything), with its work directory under the scratch root.
   procedure Make_Scratch (F : in out Fixture) is
   begin
      for I in 1 .. 24 loop
         declare
            N : constant String := Trim (Natural'Image (I));
         begin
            Write_Repo_File
              (F, "src/a" & N & ".aa", "let a" & N & " = 1" & LF);
            Write_Repo_File
              (F, "lib/b" & N & ".aa", "let b" & N & " = 1" & LF);
         end;
      end loop;
      Make_Repo (F, "ssh://git@example.invalid/x/repo.git");
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
   end Make_Scratch;

   function Index_File (F : Fixture) return String is
     (Work (F) & "/_code_index.json");

   procedure Refresh (F : Fixture) is
   begin
      Assert_Exit
        (Run_Fake (F, "index", "refresh"), 0,
         "index refresh");
   end Refresh;

   --  The key `index lookup` gives each tracked file: the text before the
   --  tab of its one output line.
   function Cluster_Keys (F : Fixture) return Sets.Set is
      Keys : Sets.Set;
   begin
      for Item of Lines (Git_Output (F, "ls-files")) loop
         declare
            Path : constant String := To_String (Item);
            R    : constant Result := Run_Fake (F, "index", "lookup", Path);
            Text : constant String := Trim (To_String (R.Output));
            Tab  : constant Natural :=
              Ada.Strings.Fixed.Index (Text, "" & ASCII.HT);
         begin
            Assert_Exit (R, 0, "index lookup " & Path);
            Assert (Tab > Text'First, "a key for " & Path & ": " & Text);
            Keys.Include (Text (Text'First .. Tab - 1));
         end;
      end loop;
      return Keys;
   end Cluster_Keys;

   procedure Refresh_Writes_The_Index (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      Assert (Exists (Index_File (F)), "_code_index.json written");
      Assert_Contains
        (Read_File (Index_File (F)), """clusters""", "the cluster list");
   end Refresh_Writes_The_Index;

   procedure Lookup_Names_A_Cluster_For_Every_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      declare
         Keys : constant Sets.Set := Cluster_Keys (F);
      begin
         Assert (Keys.Contains ("src"), "the src cluster");
         Assert (Keys.Contains ("lib"), "the lib cluster");
      end;
   end Lookup_Names_A_Cluster_For_Every_File;

   procedure Map_Prints_One_Line_Per_Cluster (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      declare
         Keys    : constant Sets.Set := Cluster_Keys (F);
         R       : constant Result   := Run_Fake (F, "index", "map");
         Map     : constant String   := To_String (R.Output);
         Entries : Natural           := 0;
      begin
         Assert_Exit (R, 0, "index map");
         for Item of Lines (Map) loop
            if Starts_With (To_String (Item), "- ") then
               Entries := Entries + 1;
            end if;
         end loop;
         Assert_Equal
           (Natural'Image (Entries), Natural'Image (Natural (Keys.Length)),
            "map lines against clusters: " & Map);
         Assert_Contains
           (Map,
            "(" & Trim (Natural'Image (Natural (Keys.Length))) & " clusters)",
            "the count in the heading");
      end;
   end Map_Prints_One_Line_Per_Cluster;

   procedure A_Second_Refresh_Changes_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      declare
         First : constant String := Read_File (Index_File (F));
      begin
         Refresh (F);
         Assert_Equal
           (Read_File (Index_File (F)), First, "the index after a refresh");
      end;
   end A_Second_Refresh_Changes_Nothing;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance: index refresh");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Refresh_Writes_The_Index'Access,
         "index refresh writes _code_index.json");
      Register_Routine
        (T, Lookup_Names_A_Cluster_For_Every_File'Access,
         "index lookup names a cluster for every tracked file");
      Register_Routine
        (T, Map_Prints_One_Line_Per_Cluster'Access,
         "index map prints one line per cluster");
      Register_Routine
        (T, A_Second_Refresh_Changes_Nothing'Access,
         "a second refresh changes nothing");
   end Register_Tests;

end Acceptance.Index_Refresh_Tests;
