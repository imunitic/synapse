with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Git_Identity;
with Synapse.Commands.Index_Refresh;
with Synapse.Core.Code_Index;
with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Repo;
with Synapse.Test_Vault;
with AUnit.Assertions;
with GNAT.OS_Lib;

package body Synapse.Commands.Index.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;

   package Store renames Synapse.Adapters.Code_Index_Store;
   package Code_Index renames Synapse.Core.Code_Index;
   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   Registry : constant String :=
     "{""ext"": {""repo"": ""u"", ""scope"": ""s""}}";

   procedure Put_Work (Dir : Scratch; Name, Text : String) is
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Path (Dir, Synapse.Test_Repo.Work_Rel & "/" & Name)));
      Synapse.Adapters.File_Bytes.Write (Path (Dir, Synapse.Test_Repo.Work_Rel & "/" & Name), Text);
   end Put_Work;

   function Two (N : Natural) return String is
     ((if N < 10 then "0" else "") &
      Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   function Work (Dir : Scratch) return String is
     (Path (Dir, Synapse.Test_Repo.Work_Rel));

   function Trimmed (S : String) return String is
     (Ada.Strings.Fixed.Trim (S, Ada.Strings.Both)
        (1 .. Ada.Strings.Fixed.Trim (S, Ada.Strings.Both)'Length -
                (if S'Length > 0 and then S (S'Last) = LF then 1 else 0)));

   --  `alpha/` holds 20 files and `beta/` 25 and a test: 45 files, more
   --  than one cluster may hold, so the tree splits into its two folders.
   procedure Setup (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Use_Work (F, Dir);
      --  A refresh stamps its index with the clock's build time.
      F.Clock.Now := To_Unbounded_String ("2026-12-15T09:12:00+01:00");
      Synapse.Test_Vault.Put_Config (Dir, "synapse-grammars.conf", Registry);
      for I in 1 .. 20 loop
         Put_File (Dir, "alpha/a" & Two (I) & ".ext", "a" & Two (I));
      end loop;
      for I in 1 .. 25 loop
         Put_File (Dir, "beta/b" & Two (I) & ".ext", "b" & Two (I));
      end loop;
      Put_File (Dir, "beta/b01_test.ext", "t");
      Commit_All (Dir);
   end Setup;

   function Read_Index (Dir : Scratch) return Code_Index.Index is
      Read : constant Store.Read_Outcome := Store.Read (Work (Dir));
   begin
      Assert (Read.Index.Found, "an index: " & To_String (Read.Why));
      return Read.Index.Value;
   end Read_Index;

   function Index_Bytes (Dir : Scratch) return String is
     (Synapse.Adapters.File_Bytes.Read (Store.Path (Work (Dir)), 10_000_000));

   function Key_At (I : Code_Index.Index; Key : String) return Natural is
   begin
      for N in 1 .. Natural (I.Clusters.Length) loop
         if To_String (I.Clusters (N).Key) = Key then
            return N;
         end if;
      end loop;
      return 0;
   end Key_At;

   function Says (F : Fixture; Text : String) return Boolean is
     (Ada.Strings.Fixed.Index (F.Console.Out_Text, Text) > 0);

   procedure Refresh_Puts_Every_File_In_One_Cluster
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert
        (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Says (F, "index refresh: 2 clusters" & LF),
         "the report: " & F.Console.Out_Text);
      declare
         I     : constant Code_Index.Index := Read_Index (Dir);
         Files : constant Synapse.Core.Text_Lists.Vector :=
           Synapse.Core.Text_Lists.Vectors.To_Vector
             (To_Unbounded_String ("beta/b01_test.ext"), 1);
         Alpha : constant Natural := Key_At (I, "alpha");
         Beta  : constant Natural := Key_At (I, "beta");
         Total : Natural := 0;
      begin
         Assert
           (Natural (I.Clusters.Length) = 2 and then Alpha > 0
            and then Beta > 0,
            "one cluster per folder: " & Code_Index.To_JSON (I));
         for C of I.Clusters loop
            Total := Total + Natural (C.Files.Length);
         end loop;
         Assert (Total = 46, "every file once");
         for I2 in 1 .. 20 loop
            Assert
              (Code_Index.Cluster_Of (I, "alpha/a" & Two (I2) & ".ext") =
               Alpha,
               "an alpha file");
         end loop;
         Assert
           (Code_Index.Cluster_Of (I, To_String (Files (1))) = Beta,
            "the test joins the file it tests");
         Assert
           (To_String (I.Clusters (Alpha).Folder) = "alpha"
            and then To_String (I.Clusters (Alpha).Name) = "alpha"
            and then To_String (I.Clusters (Alpha).Namespace) = "",
            "folder and fallback name");
         Assert
           (To_String (I.Repo) = "widget"
            and then To_String (I.Branch) = "main"
            and then To_String (I.Head) =
              Trimmed (Git (Repo (Dir), "rev-parse", "HEAD")),
            "the checkout: " & To_String (I.Repo) & " " &
            To_String (I.Branch) & " " & To_String (I.Head));
         declare
            S : constant Store.Stamp := Store.Read_Stamp (Work (Dir));
         begin
            Assert
              (S.Found and then To_String (I.Root) = Repo (Dir)
               and then To_String (S.Root) = Repo (Dir)
               and then To_String (S.Built) = "2026-12-15 09:12"
               and then S.Clusters = 2
               and then S.Areas = Natural (I.Areas.Length),
               "the stamp: " & To_String (S.Root) & " " &
               To_String (S.Built) & S.Clusters'Image & S.Areas'Image);
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Refresh_Puts_Every_File_In_One_Cluster;

   procedure A_Second_Refresh_With_No_Change_Writes_The_Same_Bytes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "first");
      declare
         Before : constant String := Index_Bytes (Dir);
      begin
         F.Console.Clear;
         Assert
           (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0,
            "second: " & F.Console.Err_Text);
         Assert (Index_Bytes (Dir) = Before, "byte-identical");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Second_Refresh_With_No_Change_Writes_The_Same_Bytes;

   procedure A_Held_Lock_Returns_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Ada.Directories.Create_Path (Store.Refresh_Lock (Work (Dir)));
      Assert
        (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "exit 0");
      Assert
        (F.Console.Err_Text = "index refresh: another refresh is running" & LF,
         "the message: " & F.Console.Err_Text);
      Assert
        (not Ada.Directories.Exists (Store.Path (Work (Dir))),
         "nothing written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Held_Lock_Returns_At_Once;

   procedure A_New_Namespace_Is_Seeded_From_The_Nearest_Sibling
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      --  A sibling namespace with an index of Remote at Head and a tags
      --  cache, the one its tags cache would be copied from.
      procedure Sibling (Namespace, Remote, Head : String) is
         I : Code_Index.Index;
         C : Code_Index.Cluster;
      begin
         C.Key  := To_Unbounded_String ("alpha");
         C.Files.Append (To_Unbounded_String ("alpha/a01.ext"));
         I.Repo   := To_Unbounded_String ("widget");
         I.Remote := To_Unbounded_String (Remote);
         I.Head   := To_Unbounded_String (Head);
         I.Clusters.Append (C);
         Store.Write
           (Path (Dir, Root_Rel & "/" & Namespace), I, "2026-12-15 09:00");
         Synapse.Adapters.File_Bytes.Write
           (Path (Dir, Root_Rel & "/" & Namespace & "/_tags_cache.bin"), "");
      end Sibling;
   begin
      Setup (F, Dir);
      declare
         Remote : constant String :=
           To_String (Synapse.Adapters.Git_Identity.Resolve (Repo (Dir)).Remote);
         First  : constant String :=
           Trimmed (Git (Repo (Dir), "rev-parse", "HEAD"));
      begin
         Put_File (Dir, "alpha/a21.ext", "a21");
         Git (Repo (Dir), "add", "-A");
         Git (Repo (Dir), "commit", "-q", "-m", "one more");
         declare
            Second : constant String :=
              Trimmed (Git (Repo (Dir), "rev-parse", "HEAD"));
         begin
            Sibling ("widget@far", Remote, First);
            Sibling ("widget@near", Remote, Second);
            Sibling ("widget@aaa", "elsewhere", Second);
            Sibling ("gadget@main", Remote, Second);
         end;
      end;
      Assert
        (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Says (F, "index refresh: seeded from widget@near" & LF),
         "the nearest sibling with this remote: " & F.Console.Out_Text);
      Assert
        (To_String (Read_Index (Dir).Clusters (1).Name) = "alpha",
         "the index is built, not copied");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_New_Namespace_Is_Seeded_From_The_Nearest_Sibling;

   procedure Lookup_And_Map_Read_The_Index (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      I   : Code_Index.Index;
      C   : Code_Index.Cluster;
      A   : Code_Index.Area;
   begin
      Use_Work (F, Dir);
      Assert (Run (Env (F), Args ("map")) = 1, "no index yet");
      Assert
        (F.Console.Err_Text =
         "No code index yet; synapse index refresh builds one." & LF,
         "says so: " & F.Console.Err_Text);
      C.Key    := To_Unbounded_String ("src/core");
      C.Folder := To_Unbounded_String ("src/core");
      C.Name   := To_Unbounded_String ("The core");
      C.Files.Append (To_Unbounded_String ("src/core/a.ext"));
      C.Area   := To_Unbounded_String ("src");
      A.Key    := To_Unbounded_String ("src");
      A.Folder := To_Unbounded_String ("src");
      A.Clusters.Append (To_Unbounded_String ("src/core"));
      A.File_Count := 1;
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (C);
      I.Areas.Append (A);
      Store.Write (Work (Dir), I, "2026-12-15 09:00");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("lookup", "src/core/a.ext")) = 0, "found");
      Assert
        (F.Console.Out_Text =
           "src/core" & HT & "The core" & HT & "src" & HT & "src" & LF,
         "cluster key and name, area key and folder name: " &
         F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("lookup", "src/other.ext")) = 1, "none");
      Assert (F.Console.Out_Text = "", "nothing printed");
      Assert (Run (Env (F), Args ("map")) = 0, "map");
      Assert
        (F.Console.Out_Text = Code_Index.Render_Area_Map (I) & LF,
         "the area map: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Clear;
      Assert (Run (Env (F), Args ("show", "src/core")) = 0, "show by key");
      Assert
        (F.Console.Out_Text = Code_Index.Show (C),
         "what it holds: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("show", "src/core/a.ext")) = 0
         and then F.Console.Out_Text = Code_Index.Show (C),
         "show by a file in it");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("show", "nothing")) = 1, "no such cluster");
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("map", "--namespace", "widget@main")) = 0,
         "by namespace");
      Assert
        (F.Console.Out_Text = Code_Index.Render_Area_Map (I) & LF,
         "the same map");
      Put_Work (Dir, "_code_index.json", "{""version"": 2}");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("lookup", "src/core/a.ext")) = 1, "corrupt");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "synapse-index: unreadable code index (") =
         1,
         "says why: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Lookup_And_Map_Read_The_Index;

   --  The cluster `src` and the cluster `src/core` in the area `src`, named
   --  `Sources`: `src` is both a cluster's key and the area's.
   function Area_Index (Dir : Scratch) return Code_Index.Index is
      I         : Code_Index.Index;
      Top, Core : Code_Index.Cluster;
      A         : Code_Index.Area;
   begin
      Top.Key    := To_Unbounded_String ("src");
      Top.Folder := To_Unbounded_String ("src");
      Top.Name   := To_Unbounded_String ("Top");
      Top.Area   := To_Unbounded_String ("src");
      Top.Files.Append (To_Unbounded_String ("src/main.ext"));
      Core.Key    := To_Unbounded_String ("src/core");
      Core.Folder := To_Unbounded_String ("src/core");
      Core.Name   := To_Unbounded_String ("The core");
      Core.Area   := To_Unbounded_String ("src");
      Core.Files.Append (To_Unbounded_String ("src/core/a.ext"));
      A.Key    := To_Unbounded_String ("src");
      A.Folder := To_Unbounded_String ("src");
      A.Name   := To_Unbounded_String ("Sources");
      A.Clusters.Append (To_Unbounded_String ("src"));
      A.Clusters.Append (To_Unbounded_String ("src/core"));
      A.File_Count := 2;
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (Top);
      I.Clusters.Append (Core);
      I.Areas.Append (A);
      Store.Write (Work (Dir), I, "2026-12-15 09:00");
      return I;
   end Area_Index;

   --  Whether Text is one JSON value followed by LF.
   function JSON_Line (Text : String) return Boolean is
     (Text'Length > 0 and then Text (Text'Last) = LF
      and then JSON.Parse (Text (Text'First .. Text'Last - 1)).Ok);

   procedure Map_And_Show_Take_Areas_And_Clusters
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Work (F, Dir);
      declare
         I : constant Code_Index.Index := Area_Index (Dir);
      begin
         Assert (Run (Env (F), Args ("map")) = 0, "map");
         Assert
           (F.Console.Out_Text = Code_Index.Render_Area_Map (I) & LF,
            "the area map: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("map", "--clusters")) = 0, "clusters");
         Assert
           (F.Console.Out_Text = Code_Index.Render_Map (I) & LF,
            "the cluster map: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("show", "Sources")) = 0, "an area");
         Assert
           (F.Console.Out_Text = Code_Index.Show_Area (I, I.Areas (1)),
            "the area's clusters: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("show", "src")) = 0, "both");
         Assert
           (F.Console.Out_Text = Code_Index.Show_Area (I, I.Areas (1)),
            "the area wins: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("show", "src", "--cluster")) = 0, "--cluster");
         Assert
           (F.Console.Out_Text = Code_Index.Show (I.Clusters (1)),
            "the cluster when asked: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("show", "nothing")) = 1, "neither");
         Assert
           (F.Console.Err_Text =
              "synapse-index: no single area or cluster is nothing;"
              & " synapse index map lists them" & LF,
            "says so: " & F.Console.Err_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("show", "Sources", "--cluster")) = 1,
            "an area's name is no cluster");
         Assert
           (F.Console.Err_Text =
              "synapse-index: no single cluster is Sources;"
              & " synapse index map lists them" & LF,
            "says so: " & F.Console.Err_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("map", "--json")) = 0, "map --json");
         Assert
           (F.Console.Out_Text = Code_Index.Map_JSON (I) & LF
            and then JSON_Line (F.Console.Out_Text),
            "the area map as JSON: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("map", "--clusters", "--json")) = 0
            and then F.Console.Out_Text = Code_Index.Cluster_Map_JSON (I) & LF
            and then JSON_Line (F.Console.Out_Text),
            "the cluster map as JSON: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("show", "src", "--cluster", "--json")) = 0
            and then F.Console.Out_Text =
              Code_Index.Show_JSON (I, I.Clusters (1)) & LF
            and then JSON_Line (F.Console.Out_Text),
            "a cluster as JSON: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("show", "--json", "src")) = 0
            and then F.Console.Out_Text =
              Code_Index.Show_Area_JSON (I, I.Areas (1)) & LF
            and then JSON_Line (F.Console.Out_Text),
            "an area as JSON: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("lookup", "src/core/a.ext")) = 0, "lookup");
         Assert
           (F.Console.Out_Text =
              "src/core" & HT & "The core" & HT & "src" & HT & "Sources" & LF,
            "four columns: " & F.Console.Out_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Map_And_Show_Take_Areas_And_Clusters;

   procedure Find_Prints_Files_Areas_And_Clusters
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Work (F, Dir);
      declare
         I : constant Code_Index.Index := Area_Index (Dir);
         pragma Unreferenced (I);
      begin
         Assert (Run (Env (F), Args ("find", "SRC")) = 0, "find");
         Assert
           (F.Console.Out_Text =
              "file" & HT & "src/main.ext" & LF &
              "file" & HT & "src/core/a.ext" & LF &
              "area" & HT & "src" & LF &
              "cluster" & HT & "src" & LF &
              "cluster" & HT & "src/core" & LF,
            "one line per hit: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("find", "src", "--limit", "1")) = 0, "limit");
         Assert
           (F.Console.Out_Text =
              "file" & HT & "src/main.ext" & LF &
              "area" & HT & "src" & LF & "cluster" & HT & "src" & LF,
            "one of each: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("find", "main", "--namespace", "widget@main"))
            = 0
            and then F.Console.Out_Text = "file" & HT & "src/main.ext" & LF,
            "by namespace: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert (Run (Env (F), Args ("find", "nothing")) = 0, "no hit");
         Assert (F.Console.Out_Text = "", "no line: " & F.Console.Out_Text);
         Assert
           (Run (Env (F), Args ("find", "src", "--namespace", "no@where")) = 1,
            "no such namespace");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Find_Prints_Files_Areas_And_Clusters;

   procedure Find_Json_Gives_Areas_And_Clusters_As_The_Maps_Do
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      --  The value of Key in the one JSON line the last command printed.
      function Printed (Key : String) return JSON.Value is
         Text : constant String := F.Console.Out_Text;
      begin
         Assert (JSON_Line (Text), "one JSON line: " & Text);
         return
           JSON.Member_Value
             (JSON.Parse (Text (Text'First .. Text'Last - 1)).Item, Key);
      end Printed;

      use type JSON.Value;
   begin
      Use_Work (F, Dir);
      declare
         I             : constant Code_Index.Index := Area_Index (Dir);
         pragma Unreferenced (I);
         Map, Clusters : JSON.Value;
      begin
         Assert (Run (Env (F), Args ("map", "--json")) = 0, "map");
         Map := Printed ("areas");
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("map", "--clusters", "--json")) = 0,
            "map --clusters");
         Clusters := Printed ("clusters");
         F.Console.Clear;
         Assert (Run (Env (F), Args ("find", "src", "--json")) = 0, "find");
         Assert
           (JSON.As_String (Printed ("repo")) = "widget"
            and then JSON.As_String (Printed ("branch")) = "main",
            "the header: " & F.Console.Out_Text);
         Assert
           (Printed ("areas") = Map and then Printed ("clusters") = Clusters,
            "as the maps give them: " & F.Console.Out_Text);
         Assert
           (JSON.Length (Printed ("files")) = 2
            and then JSON.To_String (JSON.Element (Printed ("files"), 2)) =
              "{""path"":""src/core/a.ext"",""cluster"":""src/core""," &
              """cluster_name"":""The core"",""area"":""src""," &
              """area_name"":""Sources""}",
            "the files: " & F.Console.Out_Text);
         Assert
           (JSON.To_String (Printed ("more")) =
              "{""files"":false,""areas"":false,""clusters"":false}",
            "nothing left out: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("find", "src", "--limit", "1", "--json")) = 0,
            "find --limit");
         Assert
           (JSON.To_String (Printed ("more")) =
              "{""files"":true,""areas"":false,""clusters"":true}",
            "what the limit cut: " & F.Console.Out_Text);
         F.Console.Clear;
         Assert
           (Run (Env (F), Args ("find", "nothing", "--json")) = 0, "none");
         Assert
           (F.Console.Out_Text =
              "{""repo"":""widget"",""branch"":""main"",""files"":[]," &
              """areas"":[],""clusters"":[],""more"":{""files"":false," &
              """areas"":false,""clusters"":false}}" & LF,
            "empty lists: " & F.Console.Out_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Find_Json_Gives_Areas_And_Clusters_As_The_Maps_Do;

   procedure Find_Takes_A_Limit_From_1_To_500 (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Code (Limit : String) return Exit_Code is
        (Run (Env (F), Args ("find", "src", "--limit", Limit)));
   begin
      Use_Work (F, Dir);
      declare
         I : constant Code_Index.Index := Area_Index (Dir);
         pragma Unreferenced (I);
      begin
         Assert (Code ("1") = 0 and then Code ("500") = 0, "the bounds");
         Assert (Code ("0") = 2, "0");
         Assert (Code ("501") = 2, "501");
         Assert (Code ("99999999999999999999") = 2, "a very large number");
         Assert (Code ("-1") = 2 and then Code ("ten") = 2, "no number");
         Assert (Code ("") = 2, "empty");
         Assert
           (Run (Env (F), Args ("find", "src", "--limit")) = 2, "dangling");
         Assert
           (Run (Env (F), Args ("map", "--limit", "5")) = 2,
            "--limit is find's");
         Assert (Run (Env (F), Args ("find")) = 2, "no text");
         Assert (Run (Env (F), Args ("find", "")) = 2, "an empty text");
         Assert (Run (Env (F), Args ("find", "a", "b")) = 2, "two texts");
         Assert
           (Run (Env (F), Args ("find", "a", "--clusters")) = 2,
            "--clusters is map's");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Find_Takes_A_Limit_From_1_To_500;

   procedure Index_Arguments_It_Does_Not_Know_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Work (F, Dir);
      Assert (Run (Env (F), Args) = 2, "no form");
      Assert (Run (Env (F), Args ("wat")) = 2, "unknown form");
      Assert (Run (Env (F), Args ("build")) = 2, "build is gone");
      Assert (Run (Env (F), Args ("refresh", "--wat")) = 2, "unknown flag");
      Assert
        (Run (Env (F), Args ("refresh", "--repo")) = 2, "--repo no value");
      Assert
        (Run (Env (F), Args ("list", "--clusters")) = 2,
         "--clusters is map's");
      Assert (Run (Env (F), Args ("lookup")) = 2, "no path");
      Assert (Run (Env (F), Args ("lookup", "a", "b")) = 2, "two paths");
      Assert (Run (Env (F), Args ("map", "x")) = 2, "map takes no path");
      Assert (Run (Env (F), Args ("map", "--namespace")) = 2, "dangling");
      Assert (Run (Env (F), Args ("show")) = 2, "show needs a cluster");
      Assert
        (Run (Env (F), Args ("map", "--cluster")) = 2, "--cluster is show's");
      Assert
        (Run (Env (F), Args ("show", "x", "--clusters")) = 2,
         "--clusters is map's");
      Assert
        (Run (Env (F), Args ("lookup", "x", "--json")) = 2,
         "--json is map's and show's");
      Assert
        (Run (Env (F), Args ("refresh", "--json")) = 2, "refresh has none");
      Assert
        (Run (Env (F), Args ("refresh", "--no-describe")) = 2,
         "describing is gone");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("--help")) = 0, "help");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text,
            "usage: synapse index refresh [--repo <dir> | --namespace")
         = 1,
         "its usage: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "synapse index map") > 0
         and then Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "synapse index list [--json]") > 0,
         "every form");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Index_Arguments_It_Does_Not_Know_Are_A_Usage_Error;

   --  The line `index list` prints for the test repository's namespace,
   --  after a refresh, with State at its end.
   function List_Line (Dir : Scratch; State : String) return String is
      S    : constant Store.Stamp := Store.Read_Stamp (Work (Dir));
      Head : constant String      := To_String (S.Head);
   begin
      return
        "- widget@main -- " & Repo (Dir) & " | built 2026-12-15 09:12 at " &
        Head (Head'First .. Head'First + 7) & " | 2 clusters," &
        S.Areas'Image & " areas | " & State & LF;
   end List_Line;

   procedure List_Shows_A_Current_Index_With_Its_Root_And_Counts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("list")) = 0, "list: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text = List_Line (Dir, "current"),
         "the line: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Shows_A_Current_Index_With_Its_Root_And_Counts;

   procedure List_Says_Behind_After_A_New_Commit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      Put_File (Dir, "alpha/new.ext", "n");
      Git (Repo (Dir), "add", "-A");
      Git (Repo (Dir), "commit", "-q", "-m", "more");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list")) = 0, "list");
      Assert
        (F.Console.Out_Text = List_Line (Dir, "behind"),
         "behind: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Says_Behind_After_A_New_Commit;

   --  Has the file at Path changed at the beginning of Year, so that a test
   --  need not wait for the clock: file times are whole seconds.
   procedure Change_In (Path : String; Year : GNAT.OS_Lib.Year_Type) is
   begin
      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
        (Path, GNAT.OS_Lib.GM_Time_Of (Year, 1, 2, 12, 0, 0));
   end Change_In;

   --  The same for the index of the test repository's namespace.
   procedure Built_In (Dir : Scratch; Year : GNAT.OS_Lib.Year_Type) is
   begin
      Change_In (Store.Stamp_Path (Work (Dir)), Year);
   end Built_In;

   --  Lists the indexes and expects State at the end of the only line.
   procedure Expect_State
     (F : aliased in out Fixture; Dir : Scratch; State, Message : String) is
   begin
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list")) = 0, "list, " & Message);
      Assert
        (Says (F, " areas | " & State & LF),
         Message & ": " & F.Console.Out_Text);
   end Expect_State;

   procedure List_Says_Behind_After_A_Change_Without_A_Commit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refresh_Then_Current (Message : String) is
      begin
         Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
         Expect_State (F, Dir, "current", "refreshed after " & Message);
      end Refresh_Then_Current;
   begin
      Setup (F, Dir);
      Refresh_Then_Current ("nothing");

      Built_In (Dir, 2020);
      Put_File (Dir, "alpha/a01.ext", "changed");
      Change_In (Repo (Dir) & "/alpha/a01.ext", 2021);
      Expect_State (F, Dir, "behind", "a known file changed");
      Refresh_Then_Current ("a change");

      Ada.Directories.Delete_File (Repo (Dir) & "/alpha/a01.ext");
      Expect_State (F, Dir, "behind", "a known file deleted");
      Refresh_Then_Current ("a deletion");

      --  The new name is older than the index: only the old one, which git
      --  gives as a second path of the entry, says that something changed.
      Git (Repo (Dir), "mv", "alpha/a02.ext", "alpha/z02.ext");
      Change_In (Repo (Dir) & "/alpha/z02.ext", 2021);
      Expect_State (F, Dir, "behind", "a known file renamed");
      Refresh_Then_Current ("a rename");

      Built_In (Dir, 2022);
      Put_File (Dir, "new folder/new.ext", "n");
      Change_In (Repo (Dir) & "/new folder/new.ext", 2023);
      Expect_State (F, Dir, "behind", "a new file");
      Refresh_Then_Current ("a new file");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Says_Behind_After_A_Change_Without_A_Commit;

   procedure List_Says_Current_When_Only_Files_Left_Out_Changed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Put_File (Dir, ".gitignore", "*.log" & LF);
      Commit_All (Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      Built_In (Dir, 2020);
      Put_File (Dir, "alpha/out.log", "ignored by git");
      Put_File (Dir, "alpha/logo.png", "binary by its name");
      Expect_State (F, Dir, "current", "only files the index leaves out");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Says_Current_When_Only_Files_Left_Out_Changed;

   procedure List_Goes_By_The_Commit_When_Git_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      Built_In (Dir, 2020);
      Put_File (Dir, "alpha/a01.ext", "changed");
      --  git status cannot read this; the head is a file of its own.
      Synapse.Adapters.File_Bytes.Write (Repo (Dir) & "/.git/index", "x");
      Expect_State (F, Dir, "current", "git status fails");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Goes_By_The_Commit_When_Git_Fails;

   procedure List_Says_Gone_When_The_Checkout_Is_Removed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      Git (Repo (Dir), "checkout", "-q", "-b", "other");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list")) = 0, "list, another branch");
      Assert
        (F.Console.Out_Text = List_Line (Dir, "gone"),
         "gone, another branch: " & F.Console.Out_Text);
      declare
         Line : constant String := List_Line (Dir, "gone");
      begin
         Delete_Tree (Repo (Dir));
         F.Console.Clear;
         Assert (Run (Env (F), Args ("list")) = 0, "list, no checkout");
         Assert
           (F.Console.Out_Text = Line,
            "gone, no checkout: " & F.Console.Out_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Says_Gone_When_The_Checkout_Is_Removed;

   procedure A_Namespace_With_Only_Refs_And_Tags_Is_Not_Listed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Work (F, Dir);
      Assert (Run (Env (F), Args ("list")) = 0, "no work root");
      Assert (F.Console.Out_Text = "", "nothing: " & F.Console.Out_Text);
      Put_Work (Dir, "../other@main/_refs.tsv", "");
      Put_Work (Dir, "../other@main/_tags_cache.bin", "");
      Put_Work (Dir, "../noat/_code_index.json", "{}");
      Assert (Run (Env (F), Args ("list")) = 0, "refs and tags");
      Assert
        (F.Console.Out_Text = "", "not listed: " & F.Console.Out_Text);
      Put_Work (Dir, "_code_index.json", "{}");
      Put_Work (Dir, "_code_index.head", "main" & LF & "abc" & LF);
      Assert (Run (Env (F), Args ("list")) = 0, "an old stamp");
      Assert
        (F.Console.Out_Text =
           "- widget@main -- unknown: its stamp is from an older version;" &
           " index refresh in its checkout records it" & LF,
         "unknown: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Namespace_With_Only_Refs_And_Tags_Is_Not_Listed;

   procedure List_Json_Gives_The_Same_Fields (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Assert (Index_Refresh.Refresh (Env (F), Repo (Dir)) = 0, "refresh");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "list --json");
      declare
         Out_Text : constant String := F.Console.Out_Text;
         Parsed   : constant JSON.Parse_Result :=
           JSON.Parse (Out_Text (Out_Text'First .. Out_Text'Last - 1));
         S        : constant Store.Stamp := Store.Read_Stamp (Work (Dir));
      begin
         Assert
           (Out_Text (Out_Text'Last) = LF and then Parsed.Ok
            and then JSON.Length (Parsed.Item) = 1,
            "one entry: " & Out_Text);
         declare
            E : constant JSON.Value := JSON.Element (Parsed.Item, 1);

            function Text (Key : String) return String is
              (JSON.As_String (JSON.Member_Value (E, Key)));

            function Number (Key : String) return Long_Long_Integer is
              (JSON.As_Integer (JSON.Member_Value (E, Key)));
         begin
            Assert
              (Text ("namespace") = "widget@main"
               and then Text ("root") = Repo (Dir)
               and then Text ("built") = "2026-12-15 09:12"
               and then Text ("head") = To_String (S.Head)
               and then Number ("clusters") = 2
               and then Number ("areas") = Long_Long_Integer (S.Areas)
               and then Text ("state") = "current",
               "the fields: " & Out_Text);
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Json_Gives_The_Same_Fields;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Index");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Refresh_Puts_Every_File_In_One_Cluster'Access,
         "Refresh puts every file in one cluster");
      Register_Routine
        (T, A_Second_Refresh_With_No_Change_Writes_The_Same_Bytes'Access,
         "A second refresh with no change writes the same bytes");
      Register_Routine
        (T, A_Held_Lock_Returns_At_Once'Access,
         "A held lock returns at once");
      Register_Routine
        (T, A_New_Namespace_Is_Seeded_From_The_Nearest_Sibling'Access,
         "A new namespace is seeded from the nearest sibling");
      Register_Routine
        (T, Lookup_And_Map_Read_The_Index'Access,
         "Lookup and map read the index");
      Register_Routine
        (T, Map_And_Show_Take_Areas_And_Clusters'Access,
         "Map and show take areas and clusters");
      Register_Routine
        (T, Find_Prints_Files_Areas_And_Clusters'Access,
         "Find prints files, areas and clusters");
      Register_Routine
        (T, Find_Json_Gives_Areas_And_Clusters_As_The_Maps_Do'Access,
         "Find json gives areas and clusters as the maps do");
      Register_Routine
        (T, Find_Takes_A_Limit_From_1_To_500'Access,
         "Find takes a limit from 1 to 500");
      Register_Routine
        (T, Index_Arguments_It_Does_Not_Know_Are_A_Usage_Error'Access,
         "Index arguments it does not know are a usage error");
      Register_Routine
        (T, List_Shows_A_Current_Index_With_Its_Root_And_Counts'Access,
         "List shows a current index with its root and counts");
      Register_Routine
        (T, List_Says_Behind_After_A_New_Commit'Access,
         "List says behind after a new commit");
      Register_Routine
        (T, List_Says_Behind_After_A_Change_Without_A_Commit'Access,
         "List says behind after a change without a commit");
      Register_Routine
        (T, List_Says_Current_When_Only_Files_Left_Out_Changed'Access,
         "List says current when only files left out changed");
      Register_Routine
        (T, List_Goes_By_The_Commit_When_Git_Fails'Access,
         "List goes by the commit when git fails");
      Register_Routine
        (T, List_Says_Gone_When_The_Checkout_Is_Removed'Access,
         "List says gone when the checkout is removed");
      Register_Routine
        (T, A_Namespace_With_Only_Refs_And_Tags_Is_Not_Listed'Access,
         "A namespace with only refs and tags is not listed");
      Register_Routine
        (T, List_Json_Gives_The_Same_Fields'Access,
         "List json gives the same fields");
   end Register_Tests;

end Synapse.Commands.Index.Tests;
