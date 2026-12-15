with AUnit.Assertions;

with Synapse.Core.Text_Lists;

package body Synapse.Core.Index_Search.Tests is

   use AUnit.Assertions;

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

   function Cluster_At
     (Key, Name : String; Files : Text_Array;
      Words     : Text_Array := [1 .. 0 => <>]) return Code_Index.Cluster is
     ((Key    => U (Key), Folder => U (Key), Name => U (Name),
       Files  => List (Files), Words => List (Words), others => <>));

   function Area_At
     (Key, Name, Parent : String; Clusters : Text_Array;
      Children, Words   : Text_Array := [1 .. 0 => <>]) return Code_Index.Area
   is
     ((Key      => U (Key), Folder => U (Key), Name => U (Name),
       Parent   => U (Parent), Children => List (Children),
       Clusters => List (Clusters), Words => List (Words), others => <>));

   --  An index of one cluster holding Files.
   function Of_Files (Files : Text_Array) return Code_Index.Index is
      Result : Code_Index.Index;
   begin
      Result.Clusters.Append (Cluster_At ("all", "all", Files));
      return Result;
   end Of_Files;

   --  The paths of the file hits, each followed by a space.
   function Paths (H : Hits) return String is
      Result : Unbounded_String;
   begin
      for Hit of H.Files loop
         Append (Result, Hit.Path & " ");
      end loop;
      return To_String (Result);
   end Paths;

   --  The keys of the area hits, each followed by a space.
   function Area_Keys (I : Code_Index.Index; H : Hits) return String is
      Result : Unbounded_String;
   begin
      for N of H.Areas loop
         Append (Result, I.Areas (N).Key & " ");
      end loop;
      return To_String (Result);
   end Area_Keys;

   --  The keys of the cluster hits, each followed by a space.
   function Cluster_Keys (I : Code_Index.Index; H : Hits) return String is
      Result : Unbounded_String;
   begin
      for N of H.Clusters loop
         Append (Result, I.Clusters (N).Key & " ");
      end loop;
      return To_String (Result);
   end Cluster_Keys;

   procedure Files_Come_By_Base_Name_Then_Length_Then_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I : constant Code_Index.Index :=
        Of_Files
          ([U ("user/a.ts"), U ("x/the-user.ts"), U ("long/er/user.ts"),
            U ("b/user.ts"), U ("a/user.ts"), U ("x/other.ts")]);
   begin
      Assert
        (Paths (Find (I, "user", 50)) =
           "a/user.ts b/user.ts long/er/user.ts x/the-user.ts user/a.ts ",
         "the order: " & Paths (Find (I, "user", 50)));
      Assert
        (Paths (Find (I, "er/us", 50)) = "long/er/user.ts ",
         "a text over a slash: " & Paths (Find (I, "er/us", 50)));
   end Files_Come_By_Base_Name_Then_Length_Then_Path;

   procedure Areas_And_Clusters_Come_By_Name_Then_Key
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      None : constant Text_Array (1 .. 0) := [others => <>];
      I    : Code_Index.Index;
   begin
      I.Clusters.Append (Cluster_At ("pay/z", "Zed", None));
      I.Clusters.Append (Cluster_At ("c", "Repay", None));
      I.Clusters.Append (Cluster_At ("b", "Payments", None));
      I.Clusters.Append (Cluster_At ("a", "Payroll", None));
      I.Clusters.Append (Cluster_At ("other", "Other", None));
      I.Areas.Append (Area_At ("pay/z", "Zed", "", None));
      I.Areas.Append (Area_At ("c", "Repay", "", None));
      I.Areas.Append (Area_At ("b", "Payments", "c", None));
      I.Areas.Append (Area_At ("a", "Payroll", "", None));
      I.Areas.Append (Area_At ("other", "Other", "", None));
      declare
         H : constant Hits := Find (I, "pay", 50);
      begin
         Assert
           (Cluster_Keys (I, H) = "a b c pay/z ",
            "the clusters: " & Cluster_Keys (I, H));
         Assert
           (Area_Keys (I, H) = "a b c pay/z ",
            "the areas, at any level: " & Area_Keys (I, H));
      end;
   end Areas_And_Clusters_Come_By_Name_Then_Key;

   procedure Ascii_Case_Is_Ignored (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      --  U+00C9 and U+00E9 in UTF-8.
      Upper_E : constant String :=
        Character'Val (16#C3#) & Character'Val (16#89#);
      Lower_E : constant String :=
        Character'Val (16#C3#) & Character'Val (16#A9#);
      I       : constant Code_Index.Index :=
        Of_Files ([U ("src/UserStore.ts"), U ("src/" & Upper_E & "T.ts")]);
   begin
      Assert
        (Paths (Find (I, "uSERs", 50)) = "src/UserStore.ts ",
         "letters in either case");
      Assert
        (Paths (Find (I, Upper_E & "t", 50)) = "src/" & Upper_E & "T.ts ",
         "the same other letter");
      Assert
        (Find (I, Lower_E & "t", 50).Files.Is_Empty,
         "another letter is another letter");
   end Ascii_Case_Is_Ignored;

   procedure Each_List_Has_Its_Limit_And_Flag (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      I : Code_Index.Index :=
        Of_Files ([U ("x/c.ts"), U ("x/b.ts"), U ("x/a.ts")]);
   begin
      I.Clusters.Append (Cluster_At ("x2", "x2", [1 => U ("y/d.ts")]));
      I.Clusters.Append (Cluster_At ("x1", "x1", [1 => U ("y/e.ts")]));
      I.Areas.Append (Area_At ("x", "x", "", [1 => U ("all")]));
      declare
         Cut   : constant Hits := Find (I, "x", 1);
         Exact : constant Hits := Find (I, "x", 3);
      begin
         Assert
           (Paths (Cut) = "x/a.ts " and then Cluster_Keys (I, Cut) = "x1 "
            and then Area_Keys (I, Cut) = "x ",
            "the best of each: " & Paths (Cut) & Cluster_Keys (I, Cut));
         Assert
           (Cut.More_Files and then Cut.More_Clusters
            and then not Cut.More_Areas,
            "more files and clusters, no more areas");
         Assert
           (Natural (Exact.Files.Length) = 3
            and then Natural (Exact.Clusters.Length) = 2
            and then not Exact.More_Files and then not Exact.More_Clusters,
            "a list as long as the limit is whole");
      end;
   end Each_List_Has_Its_Limit_And_Flag;

   procedure A_Word_Finds_Its_Area_And_Cluster (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I : Code_Index.Index;
   begin
      I.Clusters.Append
        (Cluster_At
           ("src", "src", [1 => U ("src/a.ts")],
            [U ("ledger"), U ("Invoice")]));
      I.Areas.Append
        (Area_At
           ("src", "src", "", [1 => U ("src")],
            Words => [1 => U ("invoice")]));
      declare
         H : constant Hits := Find (I, "invo", 50);
      begin
         Assert
           (H.Files.Is_Empty and then Cluster_Keys (I, H) = "src "
            and then Area_Keys (I, H) = "src ",
            "both by a word, no file");
      end;
   end A_Word_Finds_Its_Area_And_Cluster;

   procedure A_File_Has_Its_Cluster_And_Deepest_Area
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      I : Code_Index.Index;
   begin
      I.Clusters.Append (Cluster_At ("src/core", "", [1 => U ("src/core/a")]));
      I.Areas.Append
        (Area_At
           ("src", "Sources", "", [1 => U ("src/core")],
            Children => [1 => U ("src/core")]));
      I.Areas.Append
        (Area_At ("src/core", "", "src", [1 => U ("src/core")]));
      declare
         Hit : constant File_Hit := Find (I, "a", 50).Files (1);
      begin
         Assert
           (To_String (Hit.Cluster_Key) = "src/core"
            and then To_String (Hit.Cluster_Name) = "core"
            and then To_String (Hit.Area_Key) = "src/core"
            and then To_String (Hit.Area_Name) = "core",
            "the deepest area, names from the folders: " &
            To_String (Hit.Cluster_Name) & " " & To_String (Hit.Area_Key) &
            " " & To_String (Hit.Area_Name));
      end;
   end A_File_Has_Its_Cluster_And_Deepest_Area;

   procedure A_Root_File_Is_Found (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      I : Code_Index.Index;
   begin
      I.Clusters.Append (Cluster_At ("", "", [1 => U ("README.md")]));
      declare
         H   : constant Hits     := Find (I, "readme", 50);
         Hit : constant File_Hit := H.Files (1);
      begin
         Assert
           (To_String (Hit.Path) = "README.md"
            and then To_String (Hit.Cluster_Key) = ""
            and then To_String (Hit.Cluster_Name) = Code_Index.Root_Name
            and then To_String (Hit.Area_Key) = ""
            and then To_String (Hit.Area_Name) = "",
            "in the root cluster, in no area");
      end;
      Assert
        (Natural (Find (I, "root", 50).Clusters.Length) = 1,
         "the root cluster by its name");
   end A_Root_File_Is_Found;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Index_Search");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Files_Come_By_Base_Name_Then_Length_Then_Path'Access,
         "Files come by base name, then length, then path");
      Register_Routine
        (T, Areas_And_Clusters_Come_By_Name_Then_Key'Access,
         "Areas and clusters come by name, then key");
      Register_Routine
        (T, Ascii_Case_Is_Ignored'Access, "ASCII case is ignored");
      Register_Routine
        (T, Each_List_Has_Its_Limit_And_Flag'Access,
         "Each list has its limit and flag");
      Register_Routine
        (T, A_Word_Finds_Its_Area_And_Cluster'Access,
         "A word finds its area and cluster");
      Register_Routine
        (T, A_File_Has_Its_Cluster_And_Deepest_Area'Access,
         "A file has its cluster and deepest area");
      Register_Routine
        (T, A_Root_File_Is_Found'Access, "A root file is found");
   end Register_Tests;

end Synapse.Core.Index_Search.Tests;
