with Ada.Characters.Latin_1;
with Ada.Strings.Fixed;

with AUnit.Assertions;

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
         List ([1 => U ("synapse_desktop/web/domain/activity.ts")])));

   function Commands return Cluster is
     ((Key           => U ("Synapse/Commands"),
       Folder        => U ("synapse/src/commands"),
       Namespace     => U ("Synapse.Commands"), Name => U ("Commands"),
       Files         => List ([1 => U ("synapse/src/commands/a.adb")]),
       Entry_Symbols => List ([1 => U ("Run")]), others => <>));

   function Sample (First, Second : Cluster) return Index is
      Result : Index :=
        (Repo   => U ("synapse"), Branch => U ("main"),
         Remote => U ("origin"), Head => U ("dfe877df"), others => <>);
   begin
      Result.Clusters.Append (First);
      Result.Clusters.Append (Second);
      return Result;
   end Sample;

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
      Original : constant Index  := Sample (Domain, Commands);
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
   end Cluster_Order_Does_Not_Change_The_Text;

   procedure Bad_Documents_Are_Refused_With_The_Member_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Good : constant String := To_JSON (Sample (Domain, Commands));

      function Replaced (From, To : String) return String is
         At_Pos : constant Natural := Ada.Strings.Fixed.Index (Good, From);
      begin
         return
           Good (Good'First .. At_Pos - 1) & To &
           Good (At_Pos + From'Length .. Good'Last);
      end Replaced;

      Version_2 : constant String :=
        Refusal (Replaced ("""version"":1", """version"":2"));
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
      Assert (Contains (Version_2, "version"), "version 2: " & Version_2);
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
        (T, Find_Takes_A_Key_A_File_A_Name_Or_A_Folder'Access,
         "Find takes a key, a file, a name or a folder");
      Register_Routine
        (T, An_Index_Round_Trips'Access, "An index round-trips");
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
        (T, Folder_Name_Is_The_Last_Segment_With_The_Stem'Access,
         "Folder_Name is the last segment with the stem");
   end Register_Tests;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Code_Index");
   end Name;

end Synapse.Core.Code_Index.Tests;
