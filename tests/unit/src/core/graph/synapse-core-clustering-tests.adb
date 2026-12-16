with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Memory_Byte_Source;

package body Synapse.Core.Clustering.Tests is

   use AUnit.Assertions;
   use type Group_Vectors.Vector;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function U (S : String) return Unbounded_String renames
     To_Unbounded_String;

   --  Count files `<key>/f<n>.adb`, keyed by their folder.
   procedure Add
     (Files : in out Keyed_File_Vectors.Vector; Key : String;
      Count : Natural)
   is
   begin
      for N in 1 .. Count loop
         Files.Append
           (Keyed_File'(Path =>
               U (Key & "/f"
                  & Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left)
                  & ".adb"),
                        Key  => U (Key)));
      end loop;
   end Add;

   function Summary (Groups : Group_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for G of Groups loop
         Append
           (Result,
            "[" & To_String (G.Key) & ":" & G.Files.Length'Image
            & (if G.Flat then " flat" else "") & "]");
      end loop;
      return To_String (Result);
   end Summary;

   procedure Expect
     (Groups : Group_Vectors.Vector; Expected : String; What : String) is
   begin
      Assert
        (Summary (Groups) = Expected,
         What & ": expected " & Expected & ", got " & Summary (Groups));
   end Expect;

   procedure Group_Key_Is_The_Folder (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Group_Key ("synapse/src/commands/a.adb") = "synapse/src/commands",
         "the folder");
      Assert (Group_Key ("README.md") = "", "a root file: """"");
   end Group_Key_Is_The_Folder;

   procedure A_Small_Tree_Is_One_Group (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a/x", 15);
      Add (Files, "a/y", 15);
      Expect (Cut (Files), "[a: 30]", "30 files, all under a");
   end A_Small_Tree_Is_One_Group;

   procedure A_Large_Tree_Splits_Into_Its_Children
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a/x", 30);
      Add (Files, "a/y", 30);
      Expect (Cut (Files), "[a/x: 30][a/y: 30]", "60 files over two");
   end A_Large_Tree_Splits_Into_Its_Children;

   procedure A_Small_Child_Joins_Its_Parent (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a", 20);
      Add (Files, "a/b", 3);
      Add (Files, "a/c", 30);
      Expect (Cut (Files), "[a: 23][a/c: 30]", "a child of 3 joins");
   end A_Small_Child_Joins_Its_Parent;

   procedure A_Small_Child_Stays_When_The_Parent_Is_Full
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a", 38);
      Add (Files, "a/b", 3);
      Expect (Cut (Files), "[a: 38][a/b: 3]", "38 + 3 is over 40");
   end A_Small_Child_Stays_When_The_Parent_Is_Full;

   procedure A_Large_Key_With_No_Children_Is_Flat
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a/flat", 90);
      Expect (Cut (Files), "[a/flat: 90 flat]", "90 files at one key");
   end A_Large_Key_With_No_Children_Is_Flat;

   procedure Input_Order_Does_Not_Change_The_Groups
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files, Reversed : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "a", 20);
      Add (Files, "a/b", 3);
      Add (Files, "a/c", 30);
      Add (Files, "d/flat", 50);
      Add (Files, "d/e", 5);
      for K in reverse Files.First_Index .. Files.Last_Index loop
         Reversed.Append (Files (K));
      end loop;
      Assert (Cut (Files) = Cut (Reversed), "same files, same groups");
      Expect
        (Cut (Files), "[a: 23][a/c: 30][d/e: 5][d/flat: 50 flat]",
         "the mixed tree: d/e has nothing to pack with and keeps its key");
   end Input_Order_Does_Not_Change_The_Groups;

   --  A parent too full to take them: small siblings share a group instead
   --  of each standing alone.
   procedure Small_Siblings_Are_Packed_Together
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "p", 36);
      for C in Character range 'a' .. 'l' loop
         Add (Files, "p/" & C, 4);
      end loop;
      --  The 36 own files take p/a to make 40; p/b to p/k pack ten to a group
      --  keyed p#b, as p is taken; p/l is left alone and keeps its key.
      Expect
        (Cut (Files), "[p: 40][p#b: 40][p/l: 4]",
         "twelve small siblings in packs");
   end Small_Siblings_Are_Packed_Together;

   --  Packs whose first members end in the same folder name (`a/ui` and
   --  `l/ui`) still get different keys: the gate merge keeps groups by key,
   --  and two with one key lost the files of one of them.
   procedure Packs_With_Same_Named_First_Members_Get_Different_Keys
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "c", 36);
      for C in Character range 'a' .. 'v' loop
         Add (Files, "c/" & C & "/ui", 4);
      end loop;
      Expect
        (Cut (Files), "[c: 40][c#b/ui: 40][c#l/ui: 40][c/v/ui: 4]",
         "two packs after c, keyed by their first member below c");
   end Packs_With_Same_Named_First_Members_Get_Different_Keys;

   --  The Ada layout: one folder of many one-package units under a parent
   --  that has its own files only through them.
   procedure Small_Groups_Pass_Up_Until_They_Fit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      Add (Files, "src/x", 30);
      Add (Files, "src/y/z", 3);
      Add (Files, "src/w", 20);
      --  src/y holds only src/y/z, so z's 3 files are keyed src/y/z; under
      --  the minimum, they pass up to src and pack with nothing, so the
      --  group keeps that key.
      Expect
        (Cut (Files), "[src/w: 20][src/x: 30][src/y/z: 3]",
         "a lone small group keeps its key");
   end Small_Groups_Pass_Up_Until_They_Fit;

   --  The usual layout: src/ holds only folders.
   procedure Small_Children_Join_A_Parent_With_No_Files
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Keyed_File_Vectors.Vector;
   begin
      --  35 at the root, so src's group of 7 cannot move up to it.
      Add (Files, "", 35);
      Add (Files, "src/a", 35);
      Add (Files, "src/b", 3);
      Add (Files, "src/c", 4);
      Add (Files, "test", 10);
      Expect
        (Cut (Files), "[: 35][src: 7][src/a: 35][test: 10]",
         "src/b and src/c join one group at src");
   end Small_Children_Join_A_Parent_With_No_Files;

   ---------------------------------------------------------------------------
   --  Splitting a flat group
   ---------------------------------------------------------------------------

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   --  Count files `d/<stem>-<n>.ts` in the flat group G.
   procedure Add_Stem (G : in out Group; Stem : String; Count : Natural) is
   begin
      for N in 1 .. Count loop
         G.Files.Append (U (To_String (G.Key) & "/" & Stem & "." & Image (N)
                         & ".ts"));
      end loop;
   end Add_Stem;

   procedure Link
     (Edges : in out Links.Edge_Vectors.Vector; From, To : String;
      Weight : Natural)
   is
   begin
      Edges.Append
        (Links.Edge'(From    => U (From), To => U (To), Weight => Weight,
                     Symbols => <>));
   end Link;

   --  Nine stems of ten; s2 and s5 strongly linked, weaker links to s1, s3
   --  and s4 from them.
   procedure Nine_Stems
     (G : out Group; Edges : out Links.Edge_Vectors.Vector) is
   begin
      G := (Key => U ("d"), Flat => True, others => <>);
      for N in 1 .. 9 loop
         Add_Stem (G, "s" & Image (N), 10);
      end loop;
      Edges.Clear;
      Link (Edges, "s2", "s5", 5);
      Link (Edges, "s5", "s2", 4);
      Link (Edges, "s1", "s2", 1);
      Link (Edges, "s1", "s5", 1);
      Link (Edges, "s3", "s5", 1);
      Link (Edges, "s4", "s2", 1);
   end Nine_Stems;

   procedure Stem_Of_Cuts_At_The_First_Dot (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Stem_Of ("web/domain/activity.ts") = "activity", "a .ts file");
      Assert
        (Stem_Of ("web/domain/activity-search.ts") = "activity-search",
         "a - does not cut");
      Assert
        (Stem_Of ("web/domain/activity.test.ts") = "activity",
         "a test file");
      Assert (Stem_Of ("run_log.rs") = "run_log", "a _ does not cut");
      Assert (Stem_Of ("a/.gitignore") = ".gitignore", "a leading dot");
   end Stem_Of_Cuts_At_The_First_Dot;

   procedure Linked_Stems_Join_Within_The_Budget
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      G     : Group;
      Edges : Links.Edge_Vectors.Vector;
   begin
      Nine_Stems (G, Edges);
      --  s2+s5 first (weight 9), then s1 (2), then s3 before s4 (1 each,
      --  s1/s3 is the earlier pair); s4 would pass 40 and stays.
      Expect
        (Split_Flat (G, Edges),
         "[d#s1: 40][d#s4: 10][d#s6: 10][d#s7: 10][d#s8: 10][d#s9: 10]",
         "90 files in nine stems");
   end Linked_Stems_Join_Within_The_Budget;

   procedure An_Unlinked_Small_Stem_Stays_Alone
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      G     : Group := (Key => U ("d"), Flat => True, others => <>);
      Edges : Links.Edge_Vectors.Vector;
   begin
      Add_Stem (G, "a", 30);
      Add_Stem (G, "b", 30);
      Add_Stem (G, "c", 3);
      Link (Edges, "a", "b", 2);
      Expect
        (Split_Flat (G, Edges), "[d#a: 30][d#b: 30][d#c: 3]",
         "nothing links c");
   end An_Unlinked_Small_Stem_Stays_Alone;

   procedure A_Large_Stem_Stays_One_Part (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      G     : Group := (Key => U ("d"), Flat => True, others => <>);
      Edges : Links.Edge_Vectors.Vector;
   begin
      Add_Stem (G, "big", 50);
      Add_Stem (G, "other", 10);
      Link (Edges, "other", "big", 3);
      Expect
        (Split_Flat (G, Edges), "[d#big: 50][d#other: 10]",
         "a stem of 50");
   end A_Large_Stem_Stays_One_Part;

   procedure Part_Keys_Are_The_Group_And_The_Smallest_Stem
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      G     : Group :=
        (Key => U ("synapse_desktop/web/domain"), Flat => True,
         others => <>);
      Edges : Links.Edge_Vectors.Vector;
      Parts : Group_Vectors.Vector;
   begin
      G.Files.Append (U ("synapse_desktop/web/domain/zeta.ts"));
      G.Files.Append (U ("synapse_desktop/web/domain/activity.test.ts"));
      G.Files.Append (U ("synapse_desktop/web/domain/activity-search.ts"));
      G.Files.Append (U ("synapse_desktop/web/domain/activity.ts"));
      G.Files.Append (U ("synapse_desktop/web/domain/beta.ts"));
      Link (Edges, "zeta", "beta", 1);
      Parts := Split_Flat (G, Edges);
      --  activity-search joins activity by prefix, zeta joins beta by edge,
      --  and the two small parts are packed into the first.
      Expect
        (Parts, "[synapse_desktop/web/domain#activity: 5]", "dir#stem");
      Assert
        (To_String (Parts (1).Files (1))
         = "synapse_desktop/web/domain/activity-search.ts",
         "files sorted");
      Assert (not Parts (1).Flat, "a part is not flat");
   end Part_Keys_Are_The_Group_And_The_Smallest_Stem;

   procedure The_Same_Input_Gives_The_Same_Parts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      G, Reversed_G         : Group;
      Edges, Reversed_Edges : Links.Edge_Vectors.Vector;
   begin
      Nine_Stems (G, Edges);
      Reversed_G := (Key => G.Key, Flat => True, others => <>);
      for K in reverse G.Files.First_Index .. G.Files.Last_Index loop
         Reversed_G.Files.Append (G.Files (K));
      end loop;
      for K in reverse Edges.First_Index .. Edges.Last_Index loop
         Reversed_Edges.Append (Edges (K));
      end loop;
      Assert
        (Split_Flat (G, Edges) = Split_Flat (Reversed_G, Reversed_Edges),
         "same input, same parts");
   end The_Same_Input_Gives_The_Same_Parts;

   --  3000 files in 1500 stems, each linked to the next three: weights are
   --  kept as parts join, not rebuilt from every edge after each join.
   procedure A_Large_Flat_Folder_Splits_Within_The_Budget
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      G     : Group := (Key => U ("d"), Flat => True, others => <>);
      Edges : Links.Edge_Vectors.Vector;
      Total : Natural := 0;
   begin
      for N in 1 .. 1_500 loop
         Add_Stem (G, "s" & Image (N), 2);
         for Step in 1 .. 3 loop
            if N + Step <= 1_500 then
               Link (Edges, "s" & Image (N), "s" & Image (N + Step), Step);
            end if;
         end loop;
      end loop;
      declare
         Parts : constant Group_Vectors.Vector := Split_Flat (G, Edges);
      begin
         for P of Parts loop
            Assert
              (Natural (P.Files.Length) <= 40,
               To_String (P.Key) & " is over 40");
            Total := Total + Natural (P.Files.Length);
         end loop;
         Assert (Total = 3_000, "every file in one part:" & Total'Image);
         Assert (Natural (Parts.Length) >= 75, "at least 3000 / 40 parts");
      end;
   end A_Large_Flat_Folder_Splits_Within_The_Budget;

   function Make (Key : String; Files : String) return Group is
      Result : Group := (Key => U (Key), others => <>);
      First  : Positive := Files'First;
   begin
      for K in Files'Range loop
         if Files (K) = ' ' then
            Result.Files.Append (U (Files (First .. K - 1)));
            First := K + 1;
         end if;
      end loop;
      if First <= Files'Last then
         Result.Files.Append (U (Files (First .. Files'Last)));
      end if;
      return Result;
   end Make;

   procedure Judged
     (Verdicts : in out Gate.Verdict_Vectors.Vector; Key : String;
      State    : Gate.Status)
   is
   begin
      Verdicts.Append
        (Gate.Verdict'(Cluster => U (Key), State => State, others => <>));
   end Judged;

   function Three_Groups return Group_Vectors.Vector is
      Result : Group_Vectors.Vector;
   begin
      Result.Append (Make ("x/a", "x/a/1.ts x/a/2.ts"));
      Result.Append (Make ("x/b", "x/b/1.ts"));
      Result.Append (Make ("x/c", "x/c/1.ts x/c/2.ts x/c/3.ts"));
      return Result;
   end Three_Groups;

   procedure A_Flagged_Group_Joins_Its_Strongest_Neighbour
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Verdicts : Gate.Verdict_Vectors.Vector;
      Edges    : Links.Edge_Vectors.Vector;
      Merged   : Group_Vectors.Vector;
   begin
      Judged (Verdicts, "x/b", Gate.Flagged);
      Judged (Verdicts, "x/a", Gate.Ok);
      Link (Edges, "x/b", "x/a", 1);
      Link (Edges, "x/b", "x/c", 3);
      Merged := Merge_Flagged (Three_Groups, Verdicts, Edges);
      Expect (Merged, "[x/a: 2][x/c: 4]", "b joins c");
      Assert
        (To_String (Merged (2).Files (1)) = "x/b/1.ts", "files sorted");
   end A_Flagged_Group_Joins_Its_Strongest_Neighbour;

   procedure A_Flagged_Group_With_No_Edge_Stays
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Verdicts : Gate.Verdict_Vectors.Vector;
      Edges    : Links.Edge_Vectors.Vector;
   begin
      Judged (Verdicts, "x/b", Gate.Flagged);
      Link (Edges, "x/a", "x/b", 5);
      Link (Edges, "x/b", "x/b", 5);
      Link (Edges, "x/b", "x/zz", 5);
      Expect
        (Merge_Flagged (Three_Groups, Verdicts, Edges), "[x/a: 2][x/b: 1][x/c: 3]",
         "only incoming, self and unknown edges");
   end A_Flagged_Group_With_No_Edge_Stays;

   procedure An_Unparseable_Group_Stays (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Verdicts : Gate.Verdict_Vectors.Vector;
      Edges    : Links.Edge_Vectors.Vector;
   begin
      Judged (Verdicts, "x/b", Gate.Unparseable);
      Link (Edges, "x/b", "x/c", 3);
      Expect
        (Merge_Flagged (Three_Groups, Verdicts, Edges), "[x/a: 2][x/b: 1][x/c: 3]",
         "unparseable");
   end An_Unparseable_Group_Stays;

   procedure A_Chain_Of_Flagged_Groups_Ends_In_The_Last
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Verdicts : Gate.Verdict_Vectors.Vector;
      Edges    : Links.Edge_Vectors.Vector;
   begin
      Judged (Verdicts, "x/a", Gate.Flagged);
      Judged (Verdicts, "x/b", Gate.Flagged);
      Link (Edges, "x/a", "x/b", 2);
      Link (Edges, "x/b", "x/c", 2);
      Expect
        (Merge_Flagged (Three_Groups, Verdicts, Edges), "[x/c: 6]",
         "a to b to c");
   end A_Chain_Of_Flagged_Groups_Ends_In_The_Last;

   procedure A_Flagged_Group_Stays_In_Its_Top_Folder_And_The_Budget
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups   : Group_Vectors.Vector := Three_Groups;
      Verdicts : Gate.Verdict_Vectors.Vector;
      Edges    : Links.Edge_Vectors.Vector;
      Big      : Group := Make ("x/big", "");
   begin
      for N in 1 .. 40 loop
         Big.Files.Append (U ("x/big/" & Image (N) & ".ts"));
      end loop;
      Groups.Append (Make ("y/d", "y/d/1.ts"));
      Groups.Append (Big);
      Judged (Verdicts, "x/b", Gate.Flagged);
      Link (Edges, "x/b", "y/d", 9);
      Link (Edges, "x/b", "x/big", 8);
      Link (Edges, "x/b", "x/a", 1);
      Expect
        (Merge_Flagged (Groups, Verdicts, Edges),
         "[x/a: 3][x/big: 40][x/c: 3][y/d: 1]",
         "not into another top folder, not past 40: into x/a");
   end A_Flagged_Group_Stays_In_Its_Top_Folder_And_The_Budget;

   procedure A_Test_Joins_The_Group_Of_Its_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups   : Group_Vectors.Vector;
      Tests    : Text_Lists.Vector;
      Attached : Group_Vectors.Vector;
   begin
      Groups.Append (Make ("web/domain#activity", "web/domain/activity.ts"));
      Groups.Append (Make ("web/domain#beta", "web/domain/beta.ts"));
      Groups.Append (Make ("java", "java/Activity.java"));
      Tests.Append (U ("web/domain/activity.test.ts"));
      Tests.Append (U ("java/ActivityTest.java"));
      Attached := Attach_Tests (Groups, Tests, Path_To_Key.Empty_Map);
      Expect
        (Attached, "[java: 2][web/domain#activity: 2][web/domain#beta: 1]",
         "same folder, same stem");
      Assert
        (To_String (Attached (2).Files (1)) = "web/domain/activity.test.ts",
         "files sorted");
   end A_Test_Joins_The_Group_Of_Its_File;

   procedure A_Test_With_No_Same_Stem_File_Goes_To_Its_Refs_Target
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups  : Group_Vectors.Vector;
      Tests   : Text_Lists.Vector;
      Targets : Path_To_Key.Map;
   begin
      Groups.Append (Make ("src/a", "src/a/x.adb"));
      Groups.Append (Make ("src/b", "src/b/y.adb"));
      Tests.Append (U ("tests/src/a/z-tests.adb"));
      Tests.Append (U ("src/a/q_test.py"));
      Targets.Insert ("tests/src/a/z-tests.adb", "src/b");
      Targets.Insert ("src/a/q_test.py", "gone");
      Expect
        (Attach_Tests (Groups, Tests, Targets), "[src/a: 2][src/b: 2]",
         "refs target, else the nearest key");
   end A_Test_With_No_Same_Stem_File_Goes_To_Its_Refs_Target;

   --  tests/unit/src mirrors synapse/src: no folder shared, the stem unique.
   procedure A_Test_In_A_Mirrored_Tree_Joins_Its_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups : Group_Vectors.Vector;
      Tests  : Text_Lists.Vector;
   begin
      Groups.Append
        (Make ("synapse/src/core",
               "synapse/src/core/synapse-core-hashing.adb "
               & "synapse/src/core/synapse-core-hashing.ads"));
      Groups.Append (Make ("synapse/src/cli", "synapse/src/cli/main.adb"));
      Tests.Append (U ("tests/unit/src/core/synapse-core-hashing-tests.adb"));
      Expect
        (Attach_Tests (Groups, Tests, Path_To_Key.Empty_Map),
         "[synapse/src/cli: 1][synapse/src/core: 3]", "by its unique stem");
   end A_Test_In_A_Mirrored_Tree_Joins_Its_File;

   function Java_Chains return Text_Lists.Vector is
      Result : Text_Lists.Vector;
   begin
      Result.Append (U ("src/main/java"));
      Result.Append (U ("src/test/java"));
      return Result;
   end Java_Chains;

   procedure Without_Chains_Marks_Each_Chain (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Without_Chains ("m/src/test/java/a/b", Java_Chains, "*") = "m/*/a/b",
         "inside");
      Assert
        (Without_Chains ("src/main/java/a", Java_Chains, "...") = ".../a",
         "at the start");
      Assert
        (Without_Chains ("m/src/main/java", Java_Chains, "*") = "m/*",
         "at the end");
      Assert
        (Without_Chains ("m/xsrc/main/java/a", Java_Chains, "*")
         = "m/xsrc/main/java/a",
         "only whole segments");
      Assert
        (Without_Chains ("m/a", Text_Lists.Vectors.Empty_Vector, "*") = "m/a",
         "no chains");
   end Without_Chains_Marks_Each_Chain;

   --  Two `Utils.java`: the stem alone cannot choose, the mirror can.
   procedure A_Test_Joins_Its_Mirror_Across_The_Chains
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups : Group_Vectors.Vector;
      Tests  : Text_Lists.Vector;
   begin
      Groups.Append
        (Make ("m/src/main/java/a", "m/src/main/java/a/Utils.java"));
      Groups.Append
        (Make ("n/src/main/java/b", "n/src/main/java/b/Utils.java"));
      Tests.Append (U ("n/src/test/java/b/UtilsTest.java"));
      Expect
        (Attach_Tests (Groups, Tests, Path_To_Key.Empty_Map, Java_Chains),
         "[m/src/main/java/a: 1][n/src/main/java/b: 2]", "its mirror");
   end A_Test_Joins_Its_Mirror_Across_The_Chains;

   --  `index` is in two groups, neither sharing a folder segment with the
   --  test: the name proves nothing, so the refs decide.
   procedure An_Ambiguous_Stem_Far_Away_Does_Not_Decide
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups  : Group_Vectors.Vector;
      Tests   : Text_Lists.Vector;
      Targets : Path_To_Key.Map;
   begin
      Groups.Append (Make ("app/a", "app/a/index.ts"));
      Groups.Append (Make ("app/b", "app/b/index.ts"));
      Tests.Append (U ("spec/index.test.ts"));
      Targets.Insert ("spec/index.test.ts", "app/b");
      Expect
        (Attach_Tests (Groups, Tests, Targets), "[app/a: 1][app/b: 2]",
         "the refs target, not the smaller key");
   end An_Ambiguous_Stem_Far_Away_Does_Not_Decide;

   procedure Unmatched_Tests_Are_Packed_By_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups : Group_Vectors.Vector;
      Tests  : Text_Lists.Vector;
   begin
      Groups.Append (Make ("app", "app/main.ts"));
      for F in Character range 'a' .. 'e' loop
         Tests.Append (U ("tests/fixtures/" & F & "/one_test.py"));
      end loop;
      Expect
        (Attach_Tests (Groups, Tests, Path_To_Key.Empty_Map),
         "[app: 1][tests/fixtures: 5]",
         "five one-file fixture folders, one group");
   end Unmatched_Tests_Are_Packed_By_Folder;

   procedure A_Flat_Folder_Of_Unmatched_Tests_Is_Split
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups : Group_Vectors.Vector;
      Tests  : Text_Lists.Vector;
   begin
      Groups.Append (Make ("app", "app/main.ts"));
      for N in 1 .. 90 loop
         Tests.Append (U ("spec/case" & Image (N) & ".test.ts"));
      end loop;
      for G of Attach_Tests (Groups, Tests, Path_To_Key.Empty_Map) loop
         Assert
           (Natural (G.Files.Length) <= 40,
            To_String (G.Key) & " is over 40:" & G.Files.Length'Image);
      end loop;
   end A_Flat_Folder_Of_Unmatched_Tests_Is_Split;

   procedure Coverage_Reports_A_Missing_And_A_Doubled_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Groups    : Group_Vectors.Vector;
      All_Files : Text_Lists.Vector;
      Result    : Coverage;
   begin
      Groups.Append (Make ("a", "a/1.ts a/2.ts"));
      Groups.Append (Make ("b", "b/1.ts a/2.ts"));
      All_Files.Append (U ("a/1.ts"));
      All_Files.Append (U ("a/2.ts"));
      All_Files.Append (U ("b/1.ts"));
      Result := Check_Coverage (Groups, All_Files);
      Assert (not Result.Ok, "not covered");
      Assert
        (Natural (Result.Duplicated.Length) = 1
         and then To_String (Result.Duplicated (1)) = "a/2.ts",
         "a/2.ts is doubled");
      Assert (Result.Uncovered.Is_Empty, "nothing missing yet");
      All_Files.Append (U ("c/1.ts"));
      Result := Check_Coverage (Groups, All_Files);
      Assert
        (Natural (Result.Uncovered.Length) = 1
         and then To_String (Result.Uncovered (1)) = "c/1.ts",
         "c/1.ts is missing");
      Groups (2) := Make ("b", "b/1.ts c/1.ts");
      Assert (Check_Coverage (Groups, All_Files).Ok, "covered once each");
   end Coverage_Reports_A_Missing_And_A_Doubled_File;

   procedure Referenced
     (Edges : in out Links.Edge_Vectors.Vector; From, To, Symbols : String)
   is
      E     : Links.Edge :=
        (From => U (From), To => U (To), Weight => 0, Symbols => <>);
      First : Positive := Symbols'First;
   begin
      for I in Symbols'Range loop
         if Symbols (I) = ' ' or else I = Symbols'Last then
            E.Symbols.Append
              (U (Symbols
                    (First .. (if Symbols (I) = ' ' then I - 1 else I))));
            First := I + 1;
         end if;
      end loop;
      E.Weight := Natural (E.Symbols.Length);
      Edges.Append (E);
   end Referenced;

   function Joined (List : Text_Lists.Vector) return String is
      Result : Unbounded_String;
   begin
      for Item of List loop
         if Length (Result) > 0 then
            Append (Result, " ");
         end if;
         Append (Result, Item);
      end loop;
      return To_String (Result);
   end Joined;

   procedure Entry_Symbols_Rank_By_Distinct_Referrers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Edges : Links.Edge_Vectors.Vector;
   begin
      Referenced (Edges, "a", "x", "Lone Wide");
      Referenced (Edges, "b", "x", "Wide");
      Referenced (Edges, "c", "x", "Wide Lone");
      Referenced (Edges, "a", "x", "Lone");
      Referenced (Edges, "x", "x", "Self");
      Referenced (Edges, "a", "y", "Elsewhere");
      Assert
        (Joined (Entry_Symbols ("x", Edges)) = "Wide Lone",
         "Wide from three, Lone from two, got "
         & Joined (Entry_Symbols ("x", Edges)));
   end Entry_Symbols_Rank_By_Distinct_Referrers;

   procedure Entry_Symbols_Are_At_Most_Five (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Edges : Links.Edge_Vectors.Vector;
   begin
      Referenced (Edges, "a", "x", "G F E D C B A");
      Referenced (Edges, "b", "x", "G");
      Assert
        (Joined (Entry_Symbols ("x", Edges)) = "G A B C D",
         "G first, then by name, five in all, got "
         & Joined (Entry_Symbols ("x", Edges)));
   end Entry_Symbols_Are_At_Most_Five;

   --  One row of a refs index.
   function Refs_Row (Name, Dir, Site : String) return String
   is (Name & ASCII.HT & Dir & ASCII.HT & "k" & ASCII.HT & Site & ASCII.HT
       & "x" & ASCII.LF);

   --  Outside_References for the cluster `x` over Table, bytewise sorted, and
   --  Symbols, separated by spaces, as `path=count` items. `x` owns x/1.ts
   --  and x/2.ts, `a` owns a/1.ts and `b` owns b/1.ts.
   function Outside (Table, Symbols : String) return String is
      Source : Adapters.Memory_Byte_Source.Source :=
        Adapters.Memory_Byte_Source.Create (Table);
      Edges  : Links.Edge_Vectors.Vector;
      Owner  : Path_To_Key.Map;
      Result : Text_Lists.Vector;
   begin
      Owner.Insert ("x/1.ts", "x");
      Owner.Insert ("x/2.ts", "x");
      Owner.Insert ("a/1.ts", "a");
      Owner.Insert ("b/1.ts", "b");
      Referenced (Edges, "a", "x", Symbols);
      for C in Outside_References (Source, "x", Edges (1).Symbols, Owner)
        .Iterate
      loop
         Result.Append
           (U (Path_Counts.Key (C) & "="
               & Ada.Strings.Fixed.Trim
                   (Path_Counts.Element (C)'Image, Ada.Strings.Left)));
      end loop;
      return Joined (Result);
   end Outside;

   procedure Expect_Outside (Table, Symbols, Expected, What : String) is
      Got : constant String := Outside (Table, Symbols);
   begin
      Assert
        (Got = Expected, What & ": expected " & Expected & ", got " & Got);
   end Expect_Outside;

   procedure Outside_References_Count_Other_Clusters_Only
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Expect_Outside
        (Refs_Row ("Open", "def", "x/1.ts:1")
         & Refs_Row ("Open", "ref", "a/1.ts:2")
         & Refs_Row ("Open", "ref", "a/1.ts:3")
         & Refs_Row ("Open", "ref", "b/1.ts:4")
         & Refs_Row ("Open", "ref", "x/1.ts:5")
         & Refs_Row ("Open", "ref", "x/2.ts:6"),
         "Open", "x/1.ts=3", "two clusters add up, x itself does not count");
      Expect_Outside
        (Refs_Row ("Open", "def", "x/1.ts:1")
         & Refs_Row ("Open", "ref", "x/2.ts:6"),
         "Open", "", "references from inside only");
   end Outside_References_Count_Other_Clusters_Only;

   procedure Outside_References_Go_To_Each_Defining_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Expect_Outside
        (Refs_Row ("Open", "def", "x/1.ts:1")
         & Refs_Row ("Open", "ref", "a/1.ts:2")
         & Refs_Row ("Shut", "def", "x/1.ts:9")
         & Refs_Row ("Shut", "ref", "a/1.ts:3")
         & Refs_Row ("Shut", "ref", "b/1.ts:3"),
         "Open Shut", "x/1.ts=3", "a file defining two symbols gets both");
      Expect_Outside
        (Refs_Row ("Open", "def", "b/1.ts:1")
         & Refs_Row ("Open", "def", "x/1.ts:1")
         & Refs_Row ("Open", "def", "x/1.ts:7")
         & Refs_Row ("Open", "def", "x/2.ts:1")
         & Refs_Row ("Open", "ref", "a/1.ts:2")
         & Refs_Row ("Open", "ref", "b/1.ts:3"),
         "Open", "x/1.ts=2 x/2.ts=2",
         "each file of x that defines it, once however often it does");
   end Outside_References_Go_To_Each_Defining_File;

   procedure Outside_References_Skip_Unknown_Symbols_And_Paths
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Expect_Outside
        (Refs_Row ("Open", "def", "x/1.ts:1")
         & Refs_Row ("Open", "def", "z/9.ts:1")
         & Refs_Row ("Open", "ref", "a/1.ts:2")
         & Refs_Row ("Open", "ref", "z/9.ts:3"),
         "Missing Open", "x/1.ts=1",
         "a symbol not in the table and a path with no owner");
   end Outside_References_Skip_Unknown_Symbols_And_Paths;

   procedure Related_Is_The_Three_Heaviest_In_Order
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Edges : Links.Edge_Vectors.Vector;
   begin
      Link (Edges, "x", "d", 1);
      Link (Edges, "x", "c", 4);
      Link (Edges, "x", "b", 4);
      Link (Edges, "x", "a", 2);
      Link (Edges, "x", "x", 9);
      Link (Edges, "y", "d", 9);
      Assert
        (Joined (Related ("x", Edges)) = "b c a",
         "heaviest first, ties by key, got " & Joined (Related ("x", Edges)));
   end Related_Is_The_Three_Heaviest_In_Order;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Group_Key_Is_The_Folder'Access, "Group_Key is the folder");
      Register_Routine
        (T, Packs_With_Same_Named_First_Members_Get_Different_Keys'Access,
         "Packs with same-named first members get different keys");
      Register_Routine
        (T, Small_Siblings_Are_Packed_Together'Access,
         "Small siblings are packed together");
      Register_Routine
        (T, Small_Groups_Pass_Up_Until_They_Fit'Access,
         "Small groups pass up until they fit");
      Register_Routine
        (T, A_Small_Tree_Is_One_Group'Access, "A small tree is one group");
      Register_Routine
        (T, A_Large_Tree_Splits_Into_Its_Children'Access,
         "A large tree splits into its children");
      Register_Routine
        (T, A_Small_Child_Joins_Its_Parent'Access,
         "A small child joins its parent");
      Register_Routine
        (T, A_Small_Child_Stays_When_The_Parent_Is_Full'Access,
         "A small child stays when the parent is full");
      Register_Routine
        (T, A_Large_Key_With_No_Children_Is_Flat'Access,
         "A large key with no children is flat");
      Register_Routine
        (T, Input_Order_Does_Not_Change_The_Groups'Access,
         "Input order does not change the groups");
      Register_Routine
        (T, Small_Children_Join_A_Parent_With_No_Files'Access,
         "Small children join a parent with no files of its own");
      Register_Routine
        (T, A_Large_Flat_Folder_Splits_Within_The_Budget'Access,
         "A large flat folder splits within the budget");
      Register_Routine
        (T, Stem_Of_Cuts_At_The_First_Dot'Access,
         "Stem_Of cuts at the first dot");
      Register_Routine
        (T, Linked_Stems_Join_Within_The_Budget'Access,
         "Linked stems join within the budget");
      Register_Routine
        (T, An_Unlinked_Small_Stem_Stays_Alone'Access,
         "An unlinked small stem stays alone");
      Register_Routine
        (T, A_Large_Stem_Stays_One_Part'Access,
         "A large stem stays one part");
      Register_Routine
        (T, Part_Keys_Are_The_Group_And_The_Smallest_Stem'Access,
         "Part keys are the group and the smallest stem");
      Register_Routine
        (T, The_Same_Input_Gives_The_Same_Parts'Access,
         "The same input gives the same parts");
      Register_Routine
        (T, A_Flagged_Group_Joins_Its_Strongest_Neighbour'Access,
         "A flagged group joins its strongest neighbour");
      Register_Routine
        (T, A_Flagged_Group_With_No_Edge_Stays'Access,
         "A flagged group with no edge stays");
      Register_Routine
        (T, An_Unparseable_Group_Stays'Access, "An unparseable group stays");
      Register_Routine
        (T, A_Chain_Of_Flagged_Groups_Ends_In_The_Last'Access,
         "A chain of flagged groups ends in the last");
      Register_Routine
        (T, A_Test_Joins_The_Group_Of_Its_File'Access,
         "A test joins the group of its file");
      Register_Routine
        (T, A_Flagged_Group_Stays_In_Its_Top_Folder_And_The_Budget'Access,
         "A flagged group stays in its top folder and the budget");
      Register_Routine
        (T, A_Test_In_A_Mirrored_Tree_Joins_Its_File'Access,
         "A test in a mirrored tree joins its file");
      Register_Routine
        (T, Without_Chains_Marks_Each_Chain'Access,
         "Without_Chains marks each chain");
      Register_Routine
        (T, A_Test_Joins_Its_Mirror_Across_The_Chains'Access,
         "A test joins its mirror across the chains");
      Register_Routine
        (T, An_Ambiguous_Stem_Far_Away_Does_Not_Decide'Access,
         "An ambiguous stem far away does not decide");
      Register_Routine
        (T, Unmatched_Tests_Are_Packed_By_Folder'Access,
         "Unmatched tests are packed by folder");
      Register_Routine
        (T, A_Flat_Folder_Of_Unmatched_Tests_Is_Split'Access,
         "A flat folder of unmatched tests is split");
      Register_Routine
        (T, A_Test_With_No_Same_Stem_File_Goes_To_Its_Refs_Target'Access,
         "A test with no same-stem file goes to its refs target");
      Register_Routine
        (T, Coverage_Reports_A_Missing_And_A_Doubled_File'Access,
         "Coverage reports a missing and a doubled file");
      Register_Routine
        (T, Entry_Symbols_Rank_By_Distinct_Referrers'Access,
         "Entry symbols rank by distinct referrers");
      Register_Routine
        (T, Entry_Symbols_Are_At_Most_Five'Access,
         "Entry symbols are at most five");
      Register_Routine
        (T, Outside_References_Count_Other_Clusters_Only'Access,
         "Outside references count other clusters only");
      Register_Routine
        (T, Outside_References_Go_To_Each_Defining_File'Access,
         "Outside references go to each defining file");
      Register_Routine
        (T, Outside_References_Skip_Unknown_Symbols_And_Paths'Access,
         "Outside references skip unknown symbols and paths");
      Register_Routine
        (T, Related_Is_The_Three_Heaviest_In_Order'Access,
         "Related is the three heaviest in order");
   end Register_Tests;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Clustering");
   end Name;

end Synapse.Core.Clustering.Tests;
