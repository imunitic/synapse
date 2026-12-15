with AUnit.Assertions;

package body Synapse.Core.Areas.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Spec is array (Positive range <>) of Placed_Cluster;

   function P (Key, Folder : String) return Placed_Cluster is
     ((Key => To_Unbounded_String (Key),
       Folder => To_Unbounded_String (Folder)));

   function Vector_Of (S : Spec) return Placed_Vectors.Vector is
      V : Placed_Vectors.Vector;
   begin
      for C of S loop
         V.Append (C);
      end loop;
      return V;
   end Vector_Of;

   --  The areas as `key=[c1,c2]` joined by spaces, for one-line asserts.
   function Image (Areas : Area_Group_Vectors.Vector) return String is
      Out_Text : Unbounded_String;
   begin
      for A of Areas loop
         if Length (Out_Text) > 0 then
            Append (Out_Text, " ");
         end if;
         Append (Out_Text, A.Key & "=[");
         for K in A.Clusters.First_Index .. A.Clusters.Last_Index loop
            if K > A.Clusters.First_Index then
               Append (Out_Text, ",");
            end if;
            Append (Out_Text, A.Clusters (K));
         end loop;
         Append (Out_Text, "]");
      end loop;
      return To_String (Out_Text);
   end Image;

   function Cut_Image (S : Spec; Max_Areas : Positive) return String is
     (Image (Cut (Vector_Of (S), Max_Areas)));

   procedure Few_Clusters_Give_One_Area_Each (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Areas : constant Area_Group_Vectors.Vector :=
        Cut (Vector_Of ([P ("b#2", "b"), P ("a", "a"), P ("b#1", "b")]), 3);
   begin
      Assert
        (Image (Areas) = "a=[a] b#1=[b#1] b#2=[b#2]",
         "one area per cluster, keyed by the cluster: " & Image (Areas));
      Assert
        (To_String (Areas (2).Folder) = "b",
         "the area takes the cluster's folder");
   end Few_Clusters_Give_One_Area_Each;

   procedure The_Largest_Area_Splits_First_Ties_To_The_Smaller_Key
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant String :=
        Cut_Image
          ([P ("c", "c"), P ("b/y", "b/y"), P ("a/x", "a/x"),
            P ("b/x", "b/x"), P ("a/y", "a/y")], 4);
   begin
      Assert (Got = "a/x=[a/x] a/y=[a/y] b=[b/x,b/y] c=[c]", Got);
   end The_Largest_Area_Splits_First_Ties_To_The_Smaller_Key;

   procedure Clusters_At_A_Split_Folder_Stay_As_Its_Area
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant String :=
        Cut_Image
          ([P ("a", "a"), P ("a/x", "a/x"), P ("a/y", "a/y"), P ("b", "b"),
            P ("c#1", "c"), P ("c#2", "c")], 5);
   begin
      Assert (Got = "a=[a] a/x=[a/x] a/y=[a/y] b=[b] c=[c#1,c#2]", Got);
   end Clusters_At_A_Split_Folder_Stay_As_Its_Area;

   procedure A_Single_Subfolder_Chain_Is_Keyed_By_Its_Deepest_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Root : constant String :=
        Cut_Image
          ([P ("x", "p/q/r/x"), P ("y", "p/q/r/y"), P ("z", "p/q/r/z")], 2);
      Child : constant String :=
        Cut_Image
          ([P ("x", "a/b/c/x"), P ("y", "a/b/c/y"), P ("d", "d"),
            P ("e", "e")], 3);
   begin
      Assert (Root = "p/q/r=[x,y,z]", "at the root: " & Root);
      Assert (Child = "a/b/c=[x,y] d=[d] e=[e]", "below a split: " & Child);
   end A_Single_Subfolder_Chain_Is_Keyed_By_Its_Deepest_Folder;

   procedure A_Split_Past_The_Limit_Is_Not_Made (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant String :=
        Cut_Image
          ([P ("x", "a/x"), P ("y", "a/y"), P ("z", "a/z"), P ("b", "b")], 3);
   begin
      Assert (Got = "a=[x,y,z] b=[b]", "the cut before the split: " & Got);
   end A_Split_Past_The_Limit_Is_Not_Made;

   procedure An_Area_With_No_Subfolders_Is_Passed_Over
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant String :=
        Cut_Image
          ([P ("a#1", "a"), P ("a#2", "a"), P ("a#3", "a"), P ("x", "b/x"),
            P ("y", "b/y")], 4);
   begin
      Assert (Got = "a=[a#1,a#2,a#3] b/x=[x] b/y=[y]", Got);
   end An_Area_With_No_Subfolders_Is_Passed_Over;

   Many : constant Spec :=
     [P ("", ""), P ("lib", "lib"), P ("lib/core/a", "lib/core/a"),
      P ("lib/core/b", "lib/core/b"), P ("lib/io#1", "lib/io"),
      P ("lib/io#2", "lib/io"), P ("app/web", "app/web"),
      P ("app/cli", "app/cli"), P ("app/cli/sub", "app/cli/sub"),
      P ("docs", "docs"), P ("tools/x/y/z", "tools/x/y/z"),
      P ("tools/x/y/w", "tools/x/y/w")];

   procedure Every_Cluster_Is_In_Exactly_One_Area
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Max in 1 .. Many'Length loop
         declare
            Areas : constant Area_Group_Vectors.Vector :=
              Cut (Vector_Of (Many), Max);
         begin
            Assert
              (Natural (Areas.Length) <= Max,
               "at most" & Max'Image & " areas: " & Image (Areas));
            for C of Many loop
               declare
                  Seen : Natural := 0;
               begin
                  for A of Areas loop
                     for K of A.Clusters loop
                        if K = C.Key then
                           Seen := Seen + 1;
                        end if;
                     end loop;
                  end loop;
                  Assert
                    (Seen = 1,
                     To_String (C.Key) & " in" & Seen'Image & " areas at"
                     & Max'Image & ": " & Image (Areas));
               end;
            end loop;
         end;
      end loop;
   end Every_Cluster_Is_In_Exactly_One_Area;

   procedure Shuffled_Input_Gives_The_Same_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Reversed : Spec (Many'Range);
      Rotated  : Spec (Many'Range);
   begin
      for K in Many'Range loop
         Reversed (K) := Many (Many'Last - K + Many'First);
         Rotated (K) :=
           Many ((K - Many'First + 5) mod Many'Length + Many'First);
      end loop;
      for Max in 1 .. Many'Length loop
         Assert
           (Cut_Image (Reversed, Max) = Cut_Image (Many, Max)
            and then Cut_Image (Rotated, Max) = Cut_Image (Many, Max),
            "the same areas at" & Max'Image & ": " & Cut_Image (Many, Max));
      end loop;
   end Shuffled_Input_Gives_The_Same_Result;

   --  The parent of each area as `key<parent` joined by spaces.
   function Parents (Areas : Area_Group_Vectors.Vector) return String is
      Out_Text : Unbounded_String;
   begin
      for A of Areas loop
         if Length (Out_Text) > 0 then
            Append (Out_Text, " ");
         end if;
         Append (Out_Text, A.Key & "<" & A.Parent);
      end loop;
      return To_String (Out_Text);
   end Parents;

   --  x holds too many clusters for the top level to split it, so it is
   --  cut again below itself.
   procedure An_Area_Past_The_Limit_Gets_Sub_Areas
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Areas : constant Area_Group_Vectors.Vector :=
        Tree
          (Vector_Of
             ([P ("x/a#1", "x/a"), P ("x/a#2", "x/a"), P ("x/b#1", "x/b"),
               P ("x/b#2", "x/b"), P ("x/c#1", "x/c"), P ("y#1", "y")]),
           3);
   begin
      Assert
        (Image (Areas) =
         "x=[x/a#1,x/a#2,x/b#1,x/b#2,x/c#1] x/a=[x/a#1,x/a#2] "
         & "x/b=[x/b#1,x/b#2] x/c=[x/c#1] y=[y#1]",
         "x and its three sub-areas: " & Image (Areas));
      Assert
        (Parents (Areas) = "x< x/a<x x/b<x x/c<x y<",
         "the sub-areas name x: " & Parents (Areas));
   end An_Area_Past_The_Limit_Gets_Sub_Areas;

   --  r has more subfolders than the limit: its largest become sub-areas
   --  and the rest one more.
   procedure Too_Many_Subfolders_Leave_An_Other_Area
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Areas : constant Area_Group_Vectors.Vector :=
        Tree
          (Vector_Of
             ([P ("r/a#1", "r/a"), P ("r/a#2", "r/a"), P ("r/a#3", "r/a"),
               P ("r/b#1", "r/b"), P ("r/b#2", "r/b"), P ("r/c", "r/c"),
               P ("r/d", "r/d"), P ("s", "s")]),
           3);
   begin
      Assert
        (Image (Areas) =
         "r=[r/a#1,r/a#2,r/a#3,r/b#1,r/b#2,r/c,r/d] r#(other)=[r/c,r/d] "
         & "r/a=[r/a#1,r/a#2,r/a#3] r/b=[r/b#1,r/b#2] s=[s]",
         "the two largest and the rest: " & Image (Areas));
      Assert
        (Parents (Areas) = "r< r#(other)<r r/a<r r/b<r s<",
         "all three below r: " & Parents (Areas));
   end Too_Many_Subfolders_Leave_An_Other_Area;

   --  Every cluster at one folder: nothing to split, however many.
   procedure A_Flat_Area_Has_No_Sub_Areas (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Areas : constant Area_Group_Vectors.Vector :=
        Tree
          (Vector_Of
             ([P ("f#1", "f"), P ("f#2", "f"), P ("f#3", "f"), P ("f#4", "f"),
               P ("g", "g")]),
           3);
   begin
      Assert
        (Parents (Areas) = "f< g<",
         "f stays one area: " & Parents (Areas));
   end A_Flat_Area_Has_No_Sub_Areas;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Areas");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Area_Past_The_Limit_Gets_Sub_Areas'Access,
         "An area past the limit gets sub-areas");
      Register_Routine
        (T, Too_Many_Subfolders_Leave_An_Other_Area'Access,
         "Too many subfolders leave an other area");
      Register_Routine
        (T, A_Flat_Area_Has_No_Sub_Areas'Access,
         "A flat area has no sub-areas");
      Register_Routine
        (T, Few_Clusters_Give_One_Area_Each'Access,
         "At most Max_Areas clusters give one area per cluster");
      Register_Routine
        (T, The_Largest_Area_Splits_First_Ties_To_The_Smaller_Key'Access,
         "The largest area splits first, ties to the smaller key");
      Register_Routine
        (T, Clusters_At_A_Split_Folder_Stay_As_Its_Area'Access,
         "Clusters directly at a split folder stay as an area of it");
      Register_Routine
        (T, A_Single_Subfolder_Chain_Is_Keyed_By_Its_Deepest_Folder'Access,
         "A single-subfolder chain is keyed by its deepest folder");
      Register_Routine
        (T, A_Split_Past_The_Limit_Is_Not_Made'Access,
         "A split that would pass the limit is not made");
      Register_Routine
        (T, An_Area_With_No_Subfolders_Is_Passed_Over'Access,
         "An area with no subfolders is passed over for the next largest");
      Register_Routine
        (T, Every_Cluster_Is_In_Exactly_One_Area'Access,
         "Every cluster is in exactly one area");
      Register_Routine
        (T, Shuffled_Input_Gives_The_Same_Result'Access,
         "Shuffled input gives the same result");
   end Register_Tests;

end Synapse.Core.Areas.Tests;
