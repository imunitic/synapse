with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Acceptance.Fixtures;
with Synapse.Core.Text_Lists;

package body Acceptance.Index_Refresh_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Fixed;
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

   --  The cluster key `index lookup` gives each tracked file: the first of
   --  the four tab-separated columns of its one output line (cluster key and
   --  name, area key and name).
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
            Assert_Equal
              (Natural'Image
                 (Ada.Strings.Fixed.Count (Text, "" & ASCII.HT)),
               Natural'Image (3), "four columns for " & Path & ": " & Text);
            Keys.Include (Text (Text'First .. Tab - 1));
         end;
      end loop;
      return Keys;
   end Cluster_Keys;

   --  The number of `- ` entry lines in a map.
   function Entries (Map : String) return Natural is
      N : Natural := 0;
   begin
      for Item of Lines (Map) loop
         if Starts_With (To_String (Item), "- ") then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Entries;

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
         Keys : constant Sets.Set := Cluster_Keys (F);
         R    : constant Result   :=
           Run_Fake (F, "index", "map", "--clusters");
         Map  : constant String   := To_String (R.Output);
      begin
         Assert_Exit (R, 0, "index map --clusters");
         Assert_Equal
           (Natural'Image (Entries (Map)),
            Natural'Image (Natural (Keys.Length)),
            "map lines against clusters: " & Map);
         Assert_Contains
           (Map,
            "(" & Trim (Natural'Image (Natural (Keys.Length))) & " clusters)",
            "the count in the heading");
      end;
   end Map_Prints_One_Line_Per_Cluster;

   --  Two clusters are fewer than the area limit, so each is its own area,
   --  keyed by the cluster's key, and each cluster names it.
   procedure Refresh_Writes_One_Area_Per_Cluster
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      declare
         Text : constant String := Read_File (Index_File (F));
      begin
         Assert_Contains (Text, """version"":2", "the version-2 document");
         Assert_Contains (Text, """areas"":[", "the area list");
         Assert_Contains (Text, "{""key"":""lib"",""folder"":""lib""",
                          "the lib area");
         Assert_Contains (Text, "{""key"":""src"",""folder"":""src""",
                          "the src area");
         Assert_Contains (Text, """area"":""lib""", "the lib cluster's area");
         Assert_Contains (Text, """area"":""src""", "the src cluster's area");
      end;
   end Refresh_Writes_One_Area_Per_Cluster;

   --  Two clusters give two areas, one each: the map heads with both counts
   --  and has one line per area.
   procedure Map_Prints_One_Line_Per_Area (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Refresh (F);
      declare
         R   : constant Result := Run_Fake (F, "index", "map");
         Map : constant String := To_String (R.Output);
      begin
         Assert_Exit (R, 0, "index map");
         Assert_Contains (Map, "(2 areas, 2 clusters):", "the area heading");
         Assert_Equal
           (Natural'Image (Entries (Map)), Natural'Image (2),
            "one line per area: " & Map);
         Assert_Contains (Map, "- lib -- lib/ | 1 cluster, 24 files",
                          "the lib area");
         Assert_Contains (Map, "synapse index show <area>",
                          "the closing line");
      end;
   end Map_Prints_One_Line_Per_Area;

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

   procedure Refresh_With_Repo_Builds_Another_Checkout
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Scratch (F);
      Assert_Exit
        (Run (F, Synapse_Fake_Bin,
              Args ("index", "refresh", "--repo", Repo (F)), Root (F)),
         0, "index refresh --repo, run outside the repository");
      Assert (Exists (Index_File (F)), "_code_index.json in its work dir");
   end Refresh_With_Repo_Builds_Another_Checkout;

   --  Two folders of tagged files. In `bus`, the file named after it is full
   --  of calls to a library, `wire.ml` is used from `app`, and both are far
   --  less dense than the eight files beside them. `app` is large enough that
   --  the repository does not fit in one cluster.
   procedure A_Refresh_Tells_A_Cluster_By_Its_Own_Names
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      Filler : constant String := 40 * ("filler line" & LF);
      F      : Fixture;
   begin
      Write_File
        (Home (F) & "/.claude/synapse-grammars.conf",
         "{""ml"": {""repo"": ""https://example.invalid/tree-sitter-ocaml"", "
         & """scope"": ""source.ocaml""}}");
      Set_Env (F, "SYNAPSE_GRAMMARS_DIR", Root (F) & "/grammars");
      Make_Dir (Root (F) & "/grammars/repos/tree-sitter-ocaml");
      Write_Repo_File
        (F, "bus/bus.ml",
         "symbol:busOpen" & LF & "symbol:busClose" & LF
         & 30 * ("ref:useEffect" & LF) & Filler);
      Write_Repo_File
        (F, "bus/wire.ml", "symbol:dispatchFrame" & LF & Filler);
      for I in 1 .. 8 loop
         declare
            N : constant String := Trim (Natural'Image (I));
         begin
            Write_Repo_File
              (F, "bus/h" & N & ".ml", "symbol:helper" & N & LF);
         end;
      end loop;
      for I in 1 .. 31 loop
         declare
            N : constant String := Trim (Natural'Image (I));
         begin
            Write_Repo_File
              (F, "app/a" & N & ".ml",
               "symbol:screen" & N & LF
               & (if I = 1 then "ref:dispatchFrame" & LF else ""));
         end;
      end loop;
      Make_Repo (F, "ssh://git@example.invalid/x/repo.git");
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
      Refresh (F);
      declare
         R     : constant Result  :=
           Run_Fake (F, "index", "show", "--cluster", "bus", "--json");
         Text  : constant String  := To_String (R.Output);
         From  : constant Natural :=
           Index (Text, """words"":[");
         Upto  : constant Natural :=
           (if From = 0 then 0
            else Index (Text, "]", From));
      begin
         Assert_Exit (R, 0, "index show --cluster bus");
         Assert_Contains
           (Text,
            """reading_set"":[""bus/bus.ml"",""bus/wire.ml"",""bus/h1.ml""]",
            "the named file, then the used one, then the densest");
         Assert (Upto > From, "a word list: " & Text);
         Assert_Contains
           (Text (From .. Upto), """bus""", "the cluster's own word");
         Assert_Lacks
           (Text (From .. Upto), """effect""", "a word of a library call");
      end;
   end A_Refresh_Tells_A_Cluster_By_Its_Own_Names;

   --  One caller is removed with git, one is only deleted from the working
   --  tree, and one stays.
   procedure A_Refresh_Forgets_Deleted_Files (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;

      function Callers return String is
        (To_String (Run_Fake (F, "callers", "shared").Output));
   begin
      Write_File
        (Home (F) & "/.claude/synapse-grammars.conf",
         "{""ml"": {""repo"": ""https://example.invalid/tree-sitter-ocaml"", "
         & """scope"": ""source.ocaml""}}");
      Set_Env (F, "SYNAPSE_GRAMMARS_DIR", Root (F) & "/grammars");
      Make_Dir (Root (F) & "/grammars/repos/tree-sitter-ocaml");
      Write_Repo_File (F, "src/def.ml", "symbol:shared" & LF);
      Write_Repo_File (F, "src/removed.ml", "ref:shared" & LF);
      Write_Repo_File (F, "src/unlinked.ml", "ref:shared" & LF);
      Write_Repo_File (F, "src/kept.ml", "ref:shared" & LF);
      Make_Repo (F, "ssh://git@example.invalid/x/repo.git");
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
      Refresh (F);
      Assert_Contains (Callers, "src/removed.ml", "a caller before");
      Assert_Contains (Callers, "src/unlinked.ml", "a caller before");

      Assert_Exit (Git (F, "rm", "-q", "src/removed.ml"), 0, "git rm");
      Assert_Exit (Git (F, "commit", "-q", "-m", "remove"), 0, "commit");
      Ada.Directories.Delete_File (Repo (F) & "/src/unlinked.ml");
      Refresh (F);
      declare
         After : constant String := Callers;
      begin
         Assert_Contains (After, "src/kept.ml", "the caller that stays");
         Assert_Lacks (After, "src/removed.ml", "a removed file");
         Assert_Lacks (After, "src/unlinked.ml", "a deleted file");
      end;
   end A_Refresh_Forgets_Deleted_Files;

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
        (T, Map_Prints_One_Line_Per_Area'Access,
         "index map prints one line per area");
      Register_Routine
        (T, Refresh_Writes_One_Area_Per_Cluster'Access,
         "a refresh writes one area per cluster");
      Register_Routine
        (T, A_Second_Refresh_Changes_Nothing'Access,
         "a second refresh changes nothing");
      Register_Routine
        (T, A_Refresh_Tells_A_Cluster_By_Its_Own_Names'Access,
         "a refresh tells a cluster by its own names");
      Register_Routine
        (T, A_Refresh_Forgets_Deleted_Files'Access,
         "a refresh forgets deleted files");
      Register_Routine
        (T, Refresh_With_Repo_Builds_Another_Checkout'Access,
         "index refresh --repo builds the index of another checkout");
   end Register_Tests;

end Acceptance.Index_Refresh_Tests;
