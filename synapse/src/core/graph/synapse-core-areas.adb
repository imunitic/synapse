package body Synapse.Core.Areas is

   use type Ada.Containers.Count_Type;

   package Text_Sorting is new Text_Lists.Vectors.Generic_Sorting;

   function Key_Before (L, R : Area_Group) return Boolean is (L.Key < R.Key);

   package Area_Sorting is new Area_Group_Vectors.Generic_Sorting (Key_Before);

   --  Whether Folder lies in the tree under Root, Root included.
   function In_Subtree (Folder, Root : String) return Boolean is
     (Root = ""
      or else Folder = Root
      or else (Folder'Length > Root'Length + 1
               and then Folder (Folder'First .. Folder'First + Root'Length)
                 = Root & "/"));

   --  The folder one level below Root on the way to Folder, which lies
   --  strictly under Root.
   function Child_Of (Folder, Root : String) return String is
      Start : constant Positive :=
        (if Root = "" then Folder'First
         else Folder'First + Root'Length + 1);
      Stop  : Natural := Folder'Last;
   begin
      for K in Start .. Folder'Last loop
         if Folder (K) = '/' then
            Stop := K - 1;
            exit;
         end if;
      end loop;
      return Folder (Folder'First .. Stop);
   end Child_Of;

   --  A working area: the clusters under its folder, or with Direct_Only
   --  only those directly at it.
   type Work_Area is record
      Folder      : Unbounded_String;
      Direct_Only : Boolean := False;
      Count       : Natural := 0;
   end record;

   package Work_Vectors is new Ada.Containers.Vectors (Positive, Work_Area);

   function Cut
     (Clusters : Placed_Vectors.Vector; Max_Areas : Positive := Limit)
      return Area_Group_Vectors.Vector
   is
      Result : Area_Group_Vectors.Vector;

      --  Whether any cluster sits directly at Root.
      function Has_Direct (Root : String) return Boolean is
      begin
         for C of Clusters loop
            if To_String (C.Folder) = Root then
               return True;
            end if;
         end loop;
         return False;
      end Has_Direct;

      --  The subfolders of Root holding clusters, each not yet chain-skipped.
      function Children (Root : String) return Text_Lists.Set is
         Found : Text_Lists.Set;
      begin
         for C of Clusters loop
            declare
               F : constant String := To_String (C.Folder);
            begin
               if F /= Root and then In_Subtree (F, Root) then
                  Found.Include (Child_Of (F, Root));
               end if;
            end;
         end loop;
         return Found;
      end Children;

      --  Root, or the deepest folder of the single-subfolder chain below it.
      function Descend (Root : String) return String is
      begin
         if not Has_Direct (Root) then
            declare
               Below : constant Text_Lists.Set := Children (Root);
            begin
               if Below.Length = 1 then
                  return Descend (Below.First_Element);
               end if;
            end;
         end if;
         return Root;
      end Descend;

      function Count_Of (A : Work_Area) return Natural is
         N : Natural := 0;
      begin
         for C of Clusters loop
            declare
               F : constant String := To_String (C.Folder);
            begin
               if (if A.Direct_Only then F = To_String (A.Folder)
                   else In_Subtree (F, To_String (A.Folder)))
               then
                  N := N + 1;
               end if;
            end;
         end loop;
         return N;
      end Count_Of;

      function Whole (Folder : String) return Work_Area is
         A : Work_Area := (Folder => To_Unbounded_String (Folder),
                           Direct_Only => False, Count => 0);
      begin
         A.Count := Count_Of (A);
         return A;
      end Whole;

      Areas : Work_Vectors.Vector;
   begin
      if Natural (Clusters.Length) <= Max_Areas then
         for C of Clusters loop
            declare
               G : Area_Group := (Key => C.Key, Folder => C.Folder,
                                  Parent => <>, Clusters => <>);
            begin
               G.Clusters.Append (C.Key);
               Result.Append (G);
            end;
         end loop;
         Area_Sorting.Sort (Result);
         return Result;
      end if;

      Areas.Append (Whole (Descend ("")));

      while Natural (Areas.Length) < Max_Areas loop
         declare
            Pick : Natural := 0;
         begin
            for K in Areas.First_Index .. Areas.Last_Index loop
               declare
                  A : constant Work_Area := Areas (K);
               begin
                  if not A.Direct_Only
                    and then not Children (To_String (A.Folder)).Is_Empty
                    and then
                      (Pick = 0
                       or else A.Count > Areas (Pick).Count
                       or else (A.Count = Areas (Pick).Count
                                and then A.Folder < Areas (Pick).Folder))
                  then
                     Pick := K;
                  end if;
               end;
            end loop;
            exit when Pick = 0;

            declare
               Root   : constant String := To_String (Areas (Pick).Folder);
               Below  : constant Text_Lists.Set := Children (Root);
               Direct : constant Boolean := Has_Direct (Root);
               After  : constant Natural :=
                 Natural (Areas.Length) - 1 + Natural (Below.Length)
                 + (if Direct then 1 else 0);
            begin
               exit when After > Max_Areas;
               if Direct then
                  Areas.Replace_Element
                    (Pick,
                     (Folder => To_Unbounded_String (Root),
                      Direct_Only => True,
                      Count => Count_Of ((Folder => To_Unbounded_String (Root),
                                          Direct_Only => True, Count => 0))));
               else
                  Areas.Delete (Pick);
               end if;
               for Child of Below loop
                  Areas.Append (Whole (Descend (Child)));
               end loop;
            end;
         end;
      end loop;

      for A of Areas loop
         declare
            G : Area_Group := (Key => A.Folder, Folder => A.Folder,
                               Parent => <>, Clusters => <>);
         begin
            for C of Clusters loop
               declare
                  F : constant String := To_String (C.Folder);
               begin
                  if (if A.Direct_Only then F = To_String (A.Folder)
                      else In_Subtree (F, To_String (A.Folder)))
                  then
                     G.Clusters.Append (C.Key);
                  end if;
               end;
            end loop;
            Text_Sorting.Sort (G.Clusters);
            Result.Append (G);
         end;
      end loop;
      Area_Sorting.Sort (Result);
      return Result;
   end Cut;

   --  The clusters of Clusters whose keys G holds.
   function Subset_Of
     (Clusters : Placed_Vectors.Vector; G : Area_Group)
      return Placed_Vectors.Vector
   is
      Result : Placed_Vectors.Vector;
   begin
      for C of Clusters loop
         if G.Clusters.Contains (C.Key) then
            Result.Append (C);
         end if;
      end loop;
      return Result;
   end Subset_Of;

   --  Whether some cluster of Subset sits below Folder and not at it.
   function Splittable
     (Subset : Placed_Vectors.Vector; Folder : String) return Boolean
   is
   begin
      for C of Subset loop
         if To_String (C.Folder) /= Folder then
            return True;
         end if;
      end loop;
      return False;
   end Splittable;

   --  Subset, all of it in the tree under Root, as its Max_Areas - 1
   --  largest subfolders of Root and one group of the rest.
   function Overflow
     (Subset : Placed_Vectors.Vector; Root, Parent_Key : String;
      Max_Areas : Positive) return Area_Group_Vectors.Vector
   is
      type Sized is record
         Folder : Unbounded_String;
         Count  : Natural := 0;
      end record;

      function Larger (L, R : Sized) return Boolean is
        (L.Count > R.Count
         or else (L.Count = R.Count and then L.Folder < R.Folder));

      package Sized_Vectors is new Ada.Containers.Vectors (Positive, Sized);
      package Sized_Sorting is new Sized_Vectors.Generic_Sorting (Larger);

      Sizes  : Sized_Vectors.Vector;
      Kept   : Text_Lists.Set;
      Result : Area_Group_Vectors.Vector;
      Rest   : Area_Group :=
        (Key      => To_Unbounded_String (Parent_Key & "#(other)"),
         Folder   => To_Unbounded_String (Root),
         Parent   => <>,
         Clusters => <>);
   begin
      for C of Subset loop
         declare
            F : constant String := To_String (C.Folder);
         begin
            if F /= Root then
               declare
                  Child : constant String := Child_Of (F, Root);
                  Found : Boolean         := False;
               begin
                  for K in Sizes.First_Index .. Sizes.Last_Index loop
                     if To_String (Sizes (K).Folder) = Child then
                        Sizes (K).Count := Sizes (K).Count + 1;
                        Found := True;
                        exit;
                     end if;
                  end loop;
                  if not Found then
                     Sizes.Append (Sized'(To_Unbounded_String (Child), 1));
                  end if;
               end;
            end if;
         end;
      end loop;
      Sized_Sorting.Sort (Sizes);
      for K in Sizes.First_Index .. Sizes.Last_Index loop
         exit when Natural (Kept.Length) >= Max_Areas - 1;
         Kept.Include (To_String (Sizes (K).Folder));
      end loop;
      for Child of Kept loop
         declare
            G : Area_Group :=
              (Key => To_Unbounded_String (Child),
               Folder => To_Unbounded_String (Child),
               Parent => <>, Clusters => <>);
         begin
            for C of Subset loop
               if In_Subtree (To_String (C.Folder), Child) then
                  G.Clusters.Append (C.Key);
               end if;
            end loop;
            Text_Sorting.Sort (G.Clusters);
            Result.Append (G);
         end;
      end loop;
      for C of Subset loop
         declare
            F : constant String := To_String (C.Folder);
         begin
            if F = Root or else not Kept.Contains (Child_Of (F, Root)) then
               Rest.Clusters.Append (C.Key);
            end if;
         end;
      end loop;
      if not Rest.Clusters.Is_Empty then
         Text_Sorting.Sort (Rest.Clusters);
         Result.Append (Rest);
      end if;
      return Result;
   end Overflow;

   function Tree
     (Clusters : Placed_Vectors.Vector; Max_Areas : Positive := Limit)
      return Area_Group_Vectors.Vector
   is
      Result : Area_Group_Vectors.Vector;
      Used   : Text_Lists.Set;

      procedure Level
        (Subset : Placed_Vectors.Vector; Parent : Area_Group; Top : Boolean)
      is
         Groups : Area_Group_Vectors.Vector := Cut (Subset, Max_Areas);
      begin
         if not Top and then Natural (Groups.Length) <= 1 then
            Groups :=
              Overflow
                (Subset, To_String (Parent.Folder), To_String (Parent.Key),
                 Max_Areas);
         end if;
         for G of Groups loop
            if not Top then
               G.Parent := Parent.Key;
               if Used.Contains (To_String (G.Key)) then
                  G.Key := Parent.Key & "#(own)";
               end if;
            end if;
            Used.Include (To_String (G.Key));
            Result.Append (G);
            declare
               Inside : constant Placed_Vectors.Vector :=
                 Subset_Of (Subset, G);
            begin
               if Natural (G.Clusters.Length) > Max_Areas
                 and then Splittable (Inside, To_String (G.Folder))
               then
                  Level (Inside, G, Top => False);
               end if;
            end;
         end loop;
      end Level;
   begin
      Level (Clusters, (others => <>), Top => True);
      Area_Sorting.Sort (Result);
      return Result;
   end Tree;

end Synapse.Core.Areas;
