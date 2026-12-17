with Ada.Characters.Latin_1;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;

package body Synapse.Core.Code_Index.Tests is

   use AUnit.Assertions;
   use type Text_Lists.Vector;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function U (S : String) return Unbounded_String renames
     To_Unbounded_String;

   type Text_Array is array (Positive range <>) of Unbounded_String;

   function List (Items : Text_Array) return Text_Lists.Vector is
      Result : Text_Lists.Vector;
   begin
      for Item of Items loop
         Result.Append (Item);
      end loop;
      return Result;
   end List;

   function Domain return Cluster is
     ((Key           => U ("synapse_desktop/web/domain#activity"),
       Folder        => U ("synapse_desktop/web/domain"),
       Namespace     => U (""),
       Name          => U ("Activity"),
       Files         =>
         List
           ([U ("synapse_desktop/web/domain/activity.ts"),
             U ("synapse_desktop/web/domain/activity-search.ts")]),
       Words         => List ([U ("activity"), U ("search"), U ("rows")]),
       Entry_Symbols => List ([U ("activityRows"), U ("searchActivity")]),
       Related       => List ([1 => U ("synapse_desktop/web/state")]),
       Reading_Set   =>
         List ([1 => U ("synapse_desktop/web/domain/activity.ts")]),
       Area          => U ("synapse_desktop/web")));

   function Commands return Cluster is
     ((Key           => U ("Synapse/Commands"),
       Folder        => U ("synapse/src/commands"),
       Namespace     => U ("Synapse.Commands"), Name => U ("Commands"),
       Files         => List ([1 => U ("synapse/src/commands/a.adb")]),
       Entry_Symbols => List ([1 => U ("Run")]), Area => U ("synapse"),
       others        => <>));

   function Web return Area is
     ((Key           => U ("synapse_desktop/web"),
       Folder        => U ("synapse_desktop/web"),
       Name          => U ("web"),
       Clusters      =>
         List ([1 => U ("synapse_desktop/web/domain#activity")]),
       File_Count    => 2,
       Words         => List ([U ("activity"), U ("rows")]),
       Entry_Symbols => List ([U ("searchActivity"), U ("activityRows")]),
       Related       => List ([1 => U ("synapse")]), others => <>));

   function Core_Area return Area is
     ((Key        => U ("synapse"), Folder => U ("synapse"),
       Name       => U ("synapse"),
       Clusters   => List ([1 => U ("Synapse/Commands")]),
       File_Count => 1, others => <>));

   function Sample (First, Second : Cluster) return Index is
      Result : Index :=
        (Repo   => U ("synapse"), Branch => U ("main"),
         Remote => U ("origin"), Head => U ("dfe877df"), others => <>);
   begin
      Result.Clusters.Append (First);
      Result.Clusters.Append (Second);
      return Result;
   end Sample;

   function With_Areas (First, Second : Area) return Index is
      Result : Index := Sample (Domain, Commands);
   begin
      Result.Areas.Append (First);
      Result.Areas.Append (Second);
      return Result;
   end With_Areas;

   function Contains (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Refusal (Text : String) return String is
      R : constant Index_Results.Result := From_JSON (Text);
   begin
      if Index_Results.Is_Success (R) then
         return "";
      end if;
      return To_String (Index_Results.Error (R));
   end Refusal;

   procedure An_Index_Round_Trips (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Original : constant Index  := With_Areas (Web, Core_Area);
      Text     : constant String := To_JSON (Original);
      Back     : constant Index_Results.Result := From_JSON (Text);
   begin
      Assert (Index_Results.Is_Success (Back), "read back: " & Refusal (Text));
      declare
         I : constant Index := Index_Results.Value (Back);
      begin
         Assert
           (To_String (I.Repo) = "synapse"
            and then To_String (I.Branch) = "main"
            and then To_String (I.Remote) = "origin"
            and then To_String (I.Head) = "dfe877df",
            "the header survives");
         Assert (Natural (I.Clusters.Length) = 2, "both clusters");
         Assert
           (To_String (I.Clusters (1).Key) = "Synapse/Commands",
            "in key order");
         Assert
           (I.Clusters (2).Words = Domain.Words,
            "the words survive, in their order");
         Assert
           (To_String (I.Clusters (2).Files (1)) =
            "synapse_desktop/web/domain/activity-search.ts",
            "files are sorted");
         Assert
           (To_String (I.Clusters (2).Area) = "synapse_desktop/web",
            "a cluster keeps its area");
         Assert (Natural (I.Areas.Length) = 2, "both areas");
         Assert
           (To_String (I.Areas (1).Key) = "synapse"
            and then To_String (I.Areas (2).Name) = "web"
            and then To_String (I.Areas (2).Folder) = "synapse_desktop/web"
            and then I.Areas (2).File_Count = 2
            and then I.Areas (2).Clusters = Web.Clusters
            and then I.Areas (2).Related = Web.Related,
            "the areas survive, in key order");
         Assert
           (I.Areas (2).Words = Web.Words,
            "area words keep their order");
         Assert
           (To_String (I.Areas (2).Entry_Symbols (1)) = "activityRows",
            "area entry symbols are sorted");
         Assert (To_JSON (I) = Text, "a second write is byte-identical");
      end;
   end An_Index_Round_Trips;

   procedure Cluster_Order_Does_Not_Change_The_Text
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (To_JSON (Sample (Domain, Commands)) =
         To_JSON (Sample (Commands, Domain)),
         "the same clusters in another order serialise identically");
      Assert
        (To_JSON (With_Areas (Web, Core_Area)) =
         To_JSON (With_Areas (Core_Area, Web)),
         "the same areas in another order serialise identically");
   end Cluster_Order_Does_Not_Change_The_Text;

   procedure Root_Survives_A_Write_And_A_Read (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Original : Index := Sample (Domain, Commands);
   begin
      Original.Root := U ("/tmp/x");
      declare
         Text : constant String := To_JSON (Original);
         Back : constant Index_Results.Result := From_JSON (Text);
      begin
         Assert
           (Contains (Text, """head"":""dfe877df"",""root"":""/tmp/x"""),
            "root follows head: " & Text);
         Assert
           (Index_Results.Is_Success (Back), "read back: " & Refusal (Text));
         Assert
           (To_String (Index_Results.Value (Back).Root) = "/tmp/x",
            "the root survives");
      end;
   end Root_Survives_A_Write_And_A_Read;

   procedure An_Index_Without_Root_Reads_With_An_Empty_Root
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Good   : constant String := To_JSON (Sample (Domain, Commands));
      From   : constant String := """root"":"""",";
      At_Pos : constant Natural := Ada.Strings.Fixed.Index (Good, From);
   begin
      Assert (At_Pos > 0, "the written index holds root: " & Good);
      declare
         Old  : constant String :=
           Good (Good'First .. At_Pos - 1)
           & Good (At_Pos + From'Length .. Good'Last);
         Back : constant Index_Results.Result := From_JSON (Old);
      begin
         Assert
           (Index_Results.Is_Success (Back), "read back: " & Refusal (Old));
         Assert
           (To_String (Index_Results.Value (Back).Root) = "",
            "the root is empty");
      end;
   end An_Index_Without_Root_Reads_With_An_Empty_Root;

   procedure Bad_Documents_Are_Refused_With_The_Member_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Good : constant String := To_JSON (With_Areas (Web, Core_Area));

      function Replaced (From, To : String) return String is
         At_Pos : constant Natural := Ada.Strings.Fixed.Index (Good, From);
      begin
         return
           Good (Good'First .. At_Pos - 1) & To &
           Good (At_Pos + From'Length .. Good'Last);
      end Replaced;

      Version_1 : constant String :=
        Refusal (Replaced ("""version"":2", """version"":1"));
      String_Count : constant String :=
        Refusal
          (Replaced
             ("""file_count"":1", """file_count"":""1"""));
      No_Files : constant String :=
        Refusal
          (Replaced
             ("""files"":[""synapse/src/commands/a.adb""],", ""));
      String_Files : constant String :=
        Refusal
          (Replaced
             ("""files"":[""synapse/src/commands/a.adb""]",
              """files"":""synapse/src/commands/a.adb"""));
   begin
      Assert (Refusal (Good) = "", "the good document reads");
      Assert
        (Contains (Version_1, "version")
         and then Contains (Version_1, "expected 2"),
         "version 1: " & Version_1);
      Assert
        (Contains (String_Count, "areas[0].file_count")
         and then Contains (String_Count, "integer"),
         "file_count as a string: " & String_Count);
      Assert
        (Contains (No_Files, "clusters[0].files")
         and then Contains (No_Files, "missing"),
         "missing files: " & No_Files);
      Assert
        (Contains (String_Files, "clusters[0].files")
         and then Contains (String_Files, "array"),
         "files as a string: " & String_Files);
   end Bad_Documents_Are_Refused_With_The_Member_Named;

   procedure Cluster_Of_Finds_The_Cluster_Holding_A_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I : constant Index := Sample (Domain, Commands);
   begin
      Assert
        (Cluster_Of (I, "synapse/src/commands/a.adb") = 2,
         "a known file");
      Assert
        (Cluster_Of (I, "synapse_desktop/web/domain/activity-search.ts") = 1,
         "a file of the first cluster");
      Assert (Cluster_Of (I, "README.md") = 0, "an unknown path");
   end Cluster_Of_Finds_The_Cluster_Holding_A_Path;

   procedure Folder_Name_Is_The_Last_Segment_With_The_Stem
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Folder_Name ("synapse_desktop/web/domain#activity") =
         "domain (activity)",
         "a split part");
      Assert (Folder_Name ("Synapse/Commands") = "Commands", "a plain key");
      Assert (Folder_Name ("docs") = "docs", "a key of one segment");
      Assert
        (Folder_Name ("") = "(root)", "the root key: " & Folder_Name (""));
      Assert
        (Folder_Name ("#activity") = "(root) (activity)",
         "a part of the root: " & Folder_Name ("#activity"));
      declare
         Chains : Text_Lists.Vector;
      begin
         Chains.Append (U ("src/main/java"));
         Assert
           (Folder_Name ("mod/src/main/java", Chains) = "mod",
            "named by the segment before the chain");
         Assert
           (Folder_Name ("src/main/java", Chains) = "(root)",
            "a chain alone is the root");
         Assert
           (Folder_Name ("mod/src/main/java/a", Chains) = "a",
            "a folder below the chain keeps its name");
      end;
   end Folder_Name_Is_The_Last_Segment_With_The_Stem;

   procedure The_Map_Shows_Chains_As_Dots (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      I : Index;
      C : Cluster;
   begin
      I.Boilerplate.Append (U ("src/main/java"));
      I.Boilerplate.Append (U ("src/test/java"));
      C.Key    := U ("mod/src/main/java/a");
      C.Folder := U ("mod/src");
      C.Name   := U ("a");
      C.Namespace := U ("a");
      C.Files.Append (U ("mod/src/main/java/a/Foo.java"));
      C.Files.Append (U ("mod/src/test/java/a/FooTest.java"));
      I.Clusters.Append (C);
      Assert
        (Ada.Strings.Fixed.Index (Render_Map (I), "- a -- mod/.../a/" & ASCII.LF)
         > 0,
         "the folder both trees share, its namespace matching: "
         & Render_Map (I));
      declare
         Back : constant Index_Results.Result := From_JSON (To_JSON (I));
      begin
         Assert
           (Index_Results.Is_Success (Back)
            and then Index_Results.Value (Back).Boilerplate = I.Boilerplate,
            "the chains round-trip");
      end;
   end The_Map_Shows_Chains_As_Dots;

   procedure The_Map_Has_One_Line_Per_Cluster (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      LF      : constant Character := Ada.Characters.Latin_1.LF;
      Closing : constant String :=
        "Inside a cluster, grep or use LSP on its files. "
        & "`synapse index lookup <path>` names a file's cluster; "
        & "`synapse index show <cluster>` lists what one holds; "
        & "`synapse callers <name>` gives call sites from the code cache.";
      Spread  : constant Cluster :=
        (Key       => U (""), Folder => U (""), Namespace => U (""),
         Name      => U ("Root"),
         Files     =>
           List
             ([U ("justfile"), U ("README.md"), U ("alire.toml"),
               U ("docs/a.md"), U ("synapse/b.adb")]),
         others    => <>);
      Plain   : Cluster := Domain;
      I       : Index := Sample (Commands, Domain);
   begin
      --  A namespace that matches its folder's last segments is not shown.
      Plain.Key := U ("synapse_desktop/web/state");
      Plain.Folder := U ("synapse_desktop/web/state");
      Plain.Namespace := U ("web::State");
      Plain.Name := U ("state");
      Plain.Words.Clear;
      Plain.Entry_Symbols.Clear;
      Plain.Related.Clear;
      I.Clusters.Append (Plain);
      I.Clusters.Append (Spread);
      Assert
        (Render_Map (I) =
           "Code index for synapse@main (4 clusters):" & LF
           & "- Root -- ./, docs/, synapse/" & LF
           & "- Commands -- synapse/src/commands/ (namespace Synapse.Commands)"
           & " | entry: Run" & LF
           & "- Activity -- synapse_desktop/web/domain/"
           & " | words: activity, search, rows"
           & " | entry: activityRows, searchActivity | uses: state" & LF
           & "- state -- synapse_desktop/web/state/" & LF
           & Closing,
         "map text: " & Render_Map (I));
      Assert
        (Render_Map (I, Limit => 2) =
           "Code index for synapse@main (4 clusters):" & LF
           & "- Root -- ./, docs/, synapse/" & LF
           & "- Activity -- synapse_desktop/web/domain/"
           & " | words: activity, search, rows"
           & " | entry: activityRows, searchActivity | uses: state" & LF
           & "+2 smaller clusters; `synapse index map` lists them all." & LF
           & Closing,
         "the two largest, ties by key: " & Render_Map (I, Limit => 2));
      Assert
        (Render_Map (I, Limit => 4) = Render_Map (I),
         "a limit the clusters fit in changes nothing");
   end The_Map_Has_One_Line_Per_Cluster;

   procedure A_Spread_Cluster_Names_Folders_Not_Files
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Spread : constant Cluster :=
        (Key   => U (""), Folder => U (""), Namespace => U (""),
         Name  => U ("Root"),
         Files =>
           List
             ([U ("a/1.adb"), U ("a/2.adb"), U ("b/1.adb"), U ("c/1.adb"),
               U ("d/e/1.adb")]),
         others => <>);
      I      : Index := Sample (Commands, Domain);
   begin
      I.Clusters.Clear;
      I.Clusters.Append (Spread);
      Assert
        (Ada.Strings.Fixed.Index
           (Render_Map (I), "- Root -- a/, b/, c/ +1 more folders") > 0,
         "three folders and a count: " & Render_Map (I));
   end A_Spread_Cluster_Names_Folders_Not_Files;

   procedure Show_Lists_What_A_Cluster_Holds (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      LF : constant Character := Ada.Characters.Latin_1.LF;
   begin
      Assert
        (Show (Domain) =
           "cluster: Activity" & LF
           & "key: synapse_desktop/web/domain#activity" & LF
           & "folder: synapse_desktop/web/domain" & LF
           & "words: activity, search, rows" & LF
           & "entry symbols: activityRows, searchActivity" & LF
           & "uses: synapse_desktop/web/state" & LF
           & "read first: synapse_desktop/web/domain/activity.ts" & LF
           & "files (2):" & LF
           & "  synapse_desktop/web/domain/activity-search.ts" & LF
           & "  synapse_desktop/web/domain/activity.ts" & LF,
         "show: " & Show (Domain));
   end Show_Lists_What_A_Cluster_Holds;

   procedure Find_Takes_A_Key_A_File_A_Name_Or_A_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I     : Index := Sample (Domain, Commands);
      Twin  : Cluster := Commands;
   begin
      Assert (Find (I, "Synapse/Commands") = 2, "by key");
      Assert
        (Find (I, "synapse_desktop/web/domain/activity.ts") = 1,
         "by a file in it");
      Assert (Find (I, "Activity") = 1, "by name");
      Assert (Find (I, "synapse/src/commands") = 2, "by folder");
      Assert (Find (I, "nothing") = 0, "none");
      Twin.Key := U ("Synapse/Other");
      I.Clusters.Append (Twin);
      Assert (Find (I, "Commands") = 0, "a name two clusters have");
      Assert (Find (I, "Synapse/Other") = 3, "a key is still one");
   end Find_Takes_A_Key_A_File_A_Name_Or_A_Folder;

   procedure Area_Of_Finds_The_Area_Holding_A_Cluster
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I : constant Index := With_Areas (Web, Core_Area);
   begin
      Assert (Area_Of (I, "Synapse/Commands") = 2, "a known cluster");
      Assert
        (Area_Of (I, "synapse_desktop/web/domain#activity") = 1,
         "a cluster of the first area");
      Assert (Area_Of (I, "nothing") = 0, "an unknown cluster");
   end Area_Of_Finds_The_Area_Holding_A_Cluster;

   procedure Find_Area_Takes_A_Key_A_Name_Or_A_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Renamed : Area  := Web;
      I       : Index := With_Areas (Web, Core_Area);
      Twin    : Area  := Web;
   begin
      Renamed.Name := U ("Desktop");
      I.Areas.Replace_Element (1, Renamed);
      Assert (Find_Area (I, "synapse") = 2, "by key");
      Assert (Find_Area (I, "Desktop") = 1, "by name");
      Assert (Find_Area (I, "synapse_desktop/web") = 1, "by key or folder");
      Assert (Find_Area (I, "nothing") = 0, "none");
      Twin.Key    := U ("other/web");
      Twin.Folder := U ("other/web");
      Twin.Name   := U ("Desktop");
      I.Areas.Append (Twin);
      Assert (Find_Area (I, "Desktop") = 0, "a name two areas have");
      Assert (Find_Area (I, "other/web") = 3, "a key is still one");
   end Find_Area_Takes_A_Key_A_Name_Or_A_Folder;

   --  A folder that is all chain, such as src/main/resources, has the name
   --  of the root too.
   procedure Find_Area_Takes_The_Root_Name_For_The_Root_First
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Root  : Area := Web;
      Chain : Area := Web;
      I     : Index;
   begin
      Chain.Key    := U ("src/main/resources");
      Chain.Folder := U ("src/main/resources");
      Chain.Name   := U (Root_Name);
      Root.Key     := U ("");
      Root.Folder  := U ("");
      Root.Name    := U (Root_Name);
      I := With_Areas (Chain, Core_Area);
      Assert (Find_Area (I, Root_Name) = 1, "by name without a root area");
      I.Areas.Append (Root);
      Assert (Find_Area (I, Root_Name) = 3, "the root before the name");
      Assert (Find_Area (I, "src/main/resources") = 1, "the other by key");
   end Find_Area_Takes_The_Root_Name_For_The_Root_First;

   function Object_Keys (V : Synapse.Core.JSON.Value) return String is
      use type Synapse.Core.JSON.Kind;
      Result : Unbounded_String;
   begin
      if Synapse.Core.JSON.Kind_Of (V) /= Synapse.Core.JSON.JSON_Object then
         return "not an object";
      end if;
      for K in 1 .. Synapse.Core.JSON.Length (V) loop
         if K > 1 then
            Append (Result, ",");
         end if;
         Append (Result, Synapse.Core.JSON.Member_Key (V, K));
      end loop;
      return To_String (Result);
   end Object_Keys;

   Area_Closing : constant String :=
     "Inside an area, `synapse index show <area>` lists its sub-areas or "
     & "its clusters and `synapse index show <cluster>` the files of one; "
     & "`synapse index lookup <path>` names a file's cluster and area; "
     & "`synapse callers <name>` gives call sites from the code cache.";

   Web_Line : constant String :=
     "- web -- synapse_desktop/web/ | 1 cluster, 2 files"
     & " | words: activity, rows | entry: searchActivity, activityRows"
     & " | uses: synapse";

   procedure The_Area_Map_Has_One_Line_Per_Area
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      LF   : constant Character := Ada.Characters.Latin_1.LF;
      Root : constant Area      :=
        (Key        => U (""), Folder => U (""), Name => U (""),
         Clusters   => List ([U ("a"), U ("b")]), File_Count => 1234,
         others     => <>);
      I    : Index := With_Areas (Web, Core_Area);
   begin
      I.Areas.Append (Root);
      Assert
        (Render_Area_Map (I) =
           "Code index for synapse@main (3 areas, 2 clusters):" & LF
           & "- (root) -- ./ | 2 clusters, 1234 files" & LF
           & "- synapse -- synapse/ | 1 cluster, 1 file" & LF
           & Web_Line & LF
           & Area_Closing,
         "area map: " & Render_Area_Map (I));
   end The_Area_Map_Has_One_Line_Per_Area;

   procedure Show_Area_Lists_The_Area_Then_Its_Clusters
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      LF : constant Character := Ada.Characters.Latin_1.LF;
      I  : constant Index     := With_Areas (Web, Core_Area);
   begin
      Assert
        (Show_Area (I, Web) =
           Web_Line & LF
           & "- Activity -- synapse_desktop/web/domain/"
           & " | words: activity, search, rows"
           & " | entry: activityRows, searchActivity | uses: state" & LF,
         "show area: " & Show_Area (I, Web));
   end Show_Area_Lists_The_Area_Then_Its_Clusters;

   --  An area with sub-areas: the map shows the top level only, `show`
   --  its sub-areas, and the chain of a cluster runs from the top down.
   procedure Sub_Areas_Are_Shown_One_Level_At_A_Time
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      LF    : constant Character := Ada.Characters.Latin_1.LF;
      Outer : constant Area :=
        (Key        => U ("synapse_desktop"), Folder => U ("synapse_desktop"),
         Name       => U ("synapse_desktop"),
         Children   => List ([1 => U ("synapse_desktop/web")]),
         Clusters   =>
           List ([1 => U ("synapse_desktop/web/domain#activity")]),
         File_Count => 2, others => <>);
      Inner : Area := Web;
      I     : Index := Sample (Domain, Commands);
   begin
      Inner.Parent := U ("synapse_desktop");
      I.Areas.Append (Outer);
      I.Areas.Append (Inner);
      I.Areas.Append (Core_Area);
      Assert
        (Render_Area_Map (I) =
           "Code index for synapse@main (2 areas, 2 clusters):" & LF
           & "- synapse -- synapse/ | 1 cluster, 1 file" & LF
           & "- synapse_desktop -- synapse_desktop/ | 1 cluster, 2 files"
           & " | 1 sub-area" & LF
           & Area_Closing,
         "top level only: " & Render_Area_Map (I));
      Assert
        (Show_Area (I, Outer) =
           "- synapse_desktop -- synapse_desktop/ | 1 cluster, 2 files"
           & " | 1 sub-area" & LF & Web_Line & LF,
         "show lists the sub-area: " & Show_Area (I, Outer));
      declare
         Chain : constant Position_Lists.Vector :=
           Area_Chain (I, "synapse_desktop/web/domain#activity");
      begin
         Assert
           (Natural (Chain.Length) = 2
            and then I.Areas (Chain (1)).Key = U ("synapse_desktop")
            and then I.Areas (Chain (2)).Key = U ("synapse_desktop/web"),
            "the chain from the top down");
      end;
   end Sub_Areas_Are_Shown_One_Level_At_A_Time;

   --  The member keys of Text's top-level object, joined by ",", or a
   --  message when Text is not a JSON object.
   function Keys (Text : String) return String is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      if not Parsed.Ok then
         return "not JSON: " & Text;
      end if;
      return Object_Keys (Parsed.Item);
   end Keys;

   procedure The_JSON_Forms_Parse_With_Their_Members
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I            : constant Index := With_Areas (Web, Core_Area);
      Area_Keys    : constant String :=
        "key,name,folder,parent,cluster_count,file_count,sub_areas,words,"
        & "entry_symbols,uses";
      Cluster_Keys : constant String :=
        "key,name,folder,area,file_count,words,entry_symbols,uses";
   begin
      Assert (Keys (Map_JSON (I)) = "repo,branch,areas", "map members");
      declare
         Doc   : constant JSON.Value :=
           JSON.Parse (Map_JSON (I)).Item;
         Areas : constant JSON.Value := JSON.Member_Value (Doc, "areas");
      begin
         Assert (JSON.Length (Areas) = 2, "two areas");
         Assert
           (Object_Keys (JSON.Element (Areas, 1)) = Area_Keys,
            "area members: " & Map_JSON (I));
         Assert
           (JSON.As_String
              (JSON.Member_Value (JSON.Element (Areas, 1), "key"))
            = "synapse",
            "areas in key order");
         Assert
           (JSON.As_String
              (JSON.Element
                 (JSON.Member_Value (JSON.Element (Areas, 2), "uses"), 1))
            = "synapse",
            "uses holds keys");
      end;
      Assert
        (Keys (Cluster_Map_JSON (I)) = "repo,branch,clusters",
         "cluster map members");
      declare
         Doc      : constant JSON.Value :=
           JSON.Parse (Cluster_Map_JSON (I)).Item;
         Clusters : constant JSON.Value :=
           JSON.Member_Value (Doc, "clusters");
      begin
         Assert (JSON.Length (Clusters) = 2, "two clusters");
         Assert
           (Object_Keys (JSON.Element (Clusters, 1)) = Cluster_Keys,
            "cluster members: " & Cluster_Map_JSON (I));
      end;
      Assert
        (Keys (Show_Area_JSON (I, Web)) = Area_Keys & ",clusters",
         "show area members: " & Show_Area_JSON (I, Web));
      declare
         Clusters : constant JSON.Value :=
           JSON.Member_Value
             (JSON.Parse (Show_Area_JSON (I, Web)).Item, "clusters");
      begin
         Assert
           (JSON.Length (Clusters) = 1
            and then Object_Keys (JSON.Element (Clusters, 1)) = Cluster_Keys,
            "the area's clusters only, in the cluster form");
      end;
      Assert
        (Keys (Show_JSON (I, Domain)) = Cluster_Keys & ",files,reading_set",
         "show members: " & Show_JSON (I, Domain));
   end The_JSON_Forms_Parse_With_Their_Members;

   procedure A_Reading_Set_Keeps_Its_Order (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Ranked : constant Text_Lists.Vector :=
        List ([U ("p/wire.ts"), U ("p/bus.ts"), U ("p/a.ts")]);
      C      : Cluster := Domain;
      Member : constant String :=
        """reading_set"":[""p/wire.ts"",""p/bus.ts"",""p/a.ts""]";
   begin
      C.Reading_Set := Ranked;
      declare
         I    : constant Index  := Sample (C, Commands);
         Back : constant Index_Results.Result := From_JSON (To_JSON (I));
      begin
         Assert (Contains (To_JSON (I), Member), "written as ranked");
         Assert (Index_Results.Is_Success (Back), "read back");
         declare
            Again : constant Index := Index_Results.Value (Back);
         begin
            Assert
              (Again.Clusters (2).Reading_Set = Ranked, "read back as ranked");
         end;
         Assert
           (Contains (Show_JSON (I, C), Member),
            "shown as ranked: " & Show_JSON (I, C));
      end;
   end A_Reading_Set_Keeps_Its_Order;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Map_Has_One_Line_Per_Cluster'Access,
         "The map has one line per cluster");
      Register_Routine
        (T, A_Spread_Cluster_Names_Folders_Not_Files'Access,
         "A spread cluster names folders, not files");
      Register_Routine
        (T, The_Map_Shows_Chains_As_Dots'Access,
         "The map shows chains as dots");
      Register_Routine
        (T, Show_Lists_What_A_Cluster_Holds'Access,
         "Show lists what a cluster holds");
      Register_Routine
        (T, The_Area_Map_Has_One_Line_Per_Area'Access,
         "The area map has one line per area");
      Register_Routine
        (T, Sub_Areas_Are_Shown_One_Level_At_A_Time'Access,
         "Sub-areas are shown one level at a time");
      Register_Routine
        (T, Show_Area_Lists_The_Area_Then_Its_Clusters'Access,
         "Show_Area lists the area, then its clusters");
      Register_Routine
        (T, The_JSON_Forms_Parse_With_Their_Members'Access,
         "The JSON forms parse with their members");
      Register_Routine
        (T, Find_Takes_A_Key_A_File_A_Name_Or_A_Folder'Access,
         "Find takes a key, a file, a name or a folder");
      Register_Routine
        (T, An_Index_Round_Trips'Access, "An index round-trips");
      Register_Routine
        (T, A_Reading_Set_Keeps_Its_Order'Access,
         "A reading set keeps its order");
      Register_Routine
        (T, Root_Survives_A_Write_And_A_Read'Access,
         "Root survives a write and a read");
      Register_Routine
        (T, An_Index_Without_Root_Reads_With_An_Empty_Root'Access,
         "An index without root reads with an empty root");
      Register_Routine
        (T, Cluster_Order_Does_Not_Change_The_Text'Access,
         "Cluster order does not change the text");
      Register_Routine
        (T, Bad_Documents_Are_Refused_With_The_Member_Named'Access,
         "Bad documents are refused with the member named");
      Register_Routine
        (T, Cluster_Of_Finds_The_Cluster_Holding_A_Path'Access,
         "Cluster_Of finds the cluster holding a path");
      Register_Routine
        (T, Area_Of_Finds_The_Area_Holding_A_Cluster'Access,
         "Area_Of finds the area holding a cluster");
      Register_Routine
        (T, Find_Area_Takes_A_Key_A_Name_Or_A_Folder'Access,
         "Find_Area takes a key, a name or a folder");
      Register_Routine
        (T, Find_Area_Takes_The_Root_Name_For_The_Root_First'Access,
         "Find_Area takes the root's name for the root first");
      Register_Routine
        (T, Folder_Name_Is_The_Last_Segment_With_The_Stem'Access,
         "Folder_Name is the last segment with the stem");
   end Register_Tests;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Code_Index");
   end Name;

end Synapse.Core.Code_Index.Tests;
