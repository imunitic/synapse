with Ada.Strings.Fixed;

with Synapse.Core.Refs;

package body Synapse.Core.Clustering is

   package Text_Sorting is new Text_Lists.Vectors.Generic_Sorting;

   function Key_Before (L, R : Group) return Boolean is (L.Key < R.Key);

   package Group_Sorting is new Group_Vectors.Generic_Sorting (Key_Before);

   ---------------------------------------------------------------------------
   --  Keys
   ---------------------------------------------------------------------------

   function Group_Key (Path : String) return String is
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
   begin
      if Slash = 0 then
         return "";
      end if;
      return Path (Path'First .. Slash - 1);
   end Group_Key;

   ---------------------------------------------------------------------------
   --  The tree of keys
   ---------------------------------------------------------------------------

   type Node is record
      --  The files directly at this key.
      Files    : Text_Lists.Vector;
      Children : Text_Lists.Set;
   end record;

   package Node_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Node);

   Root : constant String := "";

   function Parent_Of (Key : String) return String is
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Key, "/", Ada.Strings.Backward);
   begin
      if Slash = 0 then
         return Root;
      end if;
      return Key (Key'First .. Slash - 1);
   end Parent_Of;

   procedure Ensure (Tree : in out Node_Maps.Map; Key : String) is
   begin
      if Tree.Contains (Key) then
         return;
      end if;
      Tree.Insert (Key, (others => <>));
      if Key /= Root then
         declare
            Parent : constant String := Parent_Of (Key);
         begin
            Ensure (Tree, Parent);
            Tree.Reference (Parent).Children.Include (Key);
         end;
      end if;
   end Ensure;

   function Count (Tree : Node_Maps.Map; Key : String) return Natural is
      Here  : Node_Maps.Constant_Reference_Type renames
        Tree.Constant_Reference (Key);
      Total : Natural := Natural (Here.Files.Length);
   begin
      for Child of Here.Children loop
         Total := Total + Count (Tree, Child);
      end loop;
      return Total;
   end Count;

   procedure Collect
     (Tree : Node_Maps.Map; Key : String; Into : in out Text_Lists.Vector)
   is
      Here : Node_Maps.Constant_Reference_Type renames
        Tree.Constant_Reference (Key);
   begin
      Into.Append_Vector (Here.Files);
      for Child of Here.Children loop
         Collect (Tree, Child, Into);
      end loop;
   end Collect;

   ---------------------------------------------------------------------------
   --  Cutting
   ---------------------------------------------------------------------------

   --  Member as a path below Key: its whole key when Key is the root or
   --  Member is not under Key. Two members of one pack have different keys,
   --  so this is unique among the packs at Key where a last segment is not
   --  (`a/ui` and `b/ui`).
   function Below (Key, Member : String) return String is
     (if Key /= Root and then Member'Length > Key'Length + 1
        and then Member (Member'First .. Member'First + Key'Length) = Key & "/"
      then Member (Member'First + Key'Length + 1 .. Member'Last)
      else Member);

   --  Packs the files directly at Key and the groups under `B.Min` that its
   --  children passed up, in key order, into groups within `B.Max`. A group
   --  that ends up under `B.Min` is passed up in turn through Left; every
   --  other goes to Into.
   --
   --  A packed group is keyed Key when it holds the files at Key, by its one
   --  member's key when it holds a single child group, and else Key, or
   --  `Key#<first member's key below Key>` once Key is taken.
   procedure Pack
     (Key   : String; Own : Text_Lists.Vector; Small : Group_Vectors.Vector;
      B     : Budget; Into : in out Group_Vectors.Vector;
      Left  : in out Group_Vectors.Vector)
   is
      Key_Used  : Boolean := False;
      Files     : Text_Lists.Vector;
      Has_Own   : Boolean := False;
      Members   : Natural := 0;
      First_Key : Unbounded_String;

      procedure Flush is
         Packed : Group;
      begin
         if Files.Is_Empty then
            return;
         end if;
         if Has_Own then
            Packed.Key := To_Unbounded_String (Key);
            Key_Used   := True;
         elsif Members = 1 then
            Packed.Key := First_Key;
         elsif not Key_Used then
            Packed.Key := To_Unbounded_String (Key);
            Key_Used   := True;
         else
            Packed.Key :=
              To_Unbounded_String
                (Key & "#" & Below (Key, To_String (First_Key)));
         end if;
         Packed.Files := Files;
         Text_Sorting.Sort (Packed.Files);
         if Natural (Packed.Files.Length) < B.Min then
            Left.Append (Packed);
         else
            Into.Append (Packed);
         end if;
         Files.Clear;
         Has_Own := False;
         Members := 0;
      end Flush;
   begin
      if Natural (Own.Length) > B.Max then
         declare
            Flat : Group :=
              (Key => To_Unbounded_String (Key), Files => Own, Flat => True);
         begin
            Text_Sorting.Sort (Flat.Files);
            Into.Append (Flat);
            Key_Used := True;
         end;
      elsif not Own.Is_Empty then
         Files   := Own;
         Has_Own := True;
      end if;

      for G of Small loop
         if Natural (Files.Length) + Natural (G.Files.Length) > B.Max then
            Flush;
         end if;
         if Members = 0 then
            First_Key := G.Key;
         end if;
         Files.Append_Vector (G.Files);
         Members := Members + 1;
      end loop;
      Flush;
   end Pack;

   procedure Walk
     (Tree : Node_Maps.Map; B : Budget; Key : String;
      Into : in out Group_Vectors.Vector;
      Left : in out Group_Vectors.Vector)
   is
      Here  : Node_Maps.Constant_Reference_Type renames
        Tree.Constant_Reference (Key);
      Small : Group_Vectors.Vector;
   begin
      --  A folder that only holds one folder says nothing of its own: the
      --  group is keyed by the deepest folder of such a chain.
      if Here.Files.Is_Empty and then Natural (Here.Children.Length) = 1 then
         Walk (Tree, B, Here.Children.First_Element, Into, Left);
         return;
      end if;
      if Count (Tree, Key) <= B.Max then
         declare
            Whole : Group := (Key => To_Unbounded_String (Key), others => <>);
         begin
            Collect (Tree, Key, Whole.Files);
            Text_Sorting.Sort (Whole.Files);
            if Natural (Whole.Files.Length) < B.Min then
               Left.Append (Whole);
            else
               Into.Append (Whole);
            end if;
         end;
         return;
      end if;

      for Child of Here.Children loop
         Walk (Tree, B, Child, Into, Small);
      end loop;
      Group_Sorting.Sort (Small);
      Pack (Key, Here.Files, Small, B, Into, Left);
   end Walk;

   function Cut
     (Files : Keyed_File_Vectors.Vector; B : Budget := (others => <>))
      return Group_Vectors.Vector
   is
      Tree   : Node_Maps.Map;
      Result : Group_Vectors.Vector;
      Left   : Group_Vectors.Vector;
   begin
      for F of Files loop
         declare
            Key : constant String := To_String (F.Key);
         begin
            Ensure (Tree, Key);
            Tree.Reference (Key).Files.Append (F.Path);
         end;
      end loop;

      if Tree.Contains (Root) then
         Walk (Tree, B, Root, Result, Left);
      end if;
      --  What is still under the minimum at the root has nowhere further up.
      Result.Append_Vector (Left);
      Group_Sorting.Sort (Result);
      return Result;
   end Cut;

   ---------------------------------------------------------------------------
   --  Splitting a flat group
   ---------------------------------------------------------------------------

   function Stem_Of (Path : String) return String is
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
      First : constant Positive :=
        (if Slash = 0 then Path'First else Slash + 1);
   begin
      for K in First + 1 .. Path'Last loop
         if Path (K) = '.' then
            return Path (First .. K - 1);
         end if;
      end loop;
      return Path (First .. Path'Last);
   end Stem_Of;

   --  A part's files, keyed by its smallest stem, so joining two parts keeps
   --  the smaller of their keys.
   package Part_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Text_Lists.Vector, "<", Text_Lists.Vectors."=");

   --  A key to another key: a stem or a group to where it went.
   package Owner_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   --  Two part keys, the smaller first and joined by `Pair_Separator`, to
   --  the weight between them. NUL sorts before every other character, so
   --  the map's order is the order of the two keys.
   package Weight_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   --  A part's key to the keys of the parts it has weight with.
   package Neighbour_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Text_Lists.Set, "<", Text_Lists.Sets."=");

   Pair_Separator : constant Character := ASCII.NUL;

   function Pair (A, B : String) return String is
     (if A < B then A & Pair_Separator & B else B & Pair_Separator & A);

   procedure Unpair (Key : String; Left, Right : out Unbounded_String) is
      Split : constant Natural :=
        Ada.Strings.Fixed.Index (Key, [1 => Pair_Separator]);
   begin
      Left  := To_Unbounded_String (Key (Key'First .. Split - 1));
      Right := To_Unbounded_String (Key (Split + 1 .. Key'Last));
   end Unpair;

   --  The weights between parts, kept as parts join: computed once from the
   --  stem edges and then updated by each join, so a join costs the edges
   --  of the two parts and not a pass over every edge.
   type Part_Graph is record
      Weights    : Weight_Maps.Map;
      Neighbours : Neighbour_Maps.Map;
   end record;

   procedure Add_Weight
     (Graph : in out Part_Graph; A, B : String; Weight : Natural)
   is
      Key : constant String := Pair (A, B);
   begin
      if Graph.Weights.Contains (Key) then
         Graph.Weights.Replace (Key, Graph.Weights (Key) + Weight);
      else
         Graph.Weights.Insert (Key, Weight);
      end if;
      if not Graph.Neighbours.Contains (A) then
         Graph.Neighbours.Insert (A, Text_Lists.Sets.Empty_Set);
      end if;
      if not Graph.Neighbours.Contains (B) then
         Graph.Neighbours.Insert (B, Text_Lists.Sets.Empty_Set);
      end if;
      Graph.Neighbours.Reference (A).Include (B);
      Graph.Neighbours.Reference (B).Include (A);
   end Add_Weight;

   --  Forgets the weight between A and B.
   procedure Drop_Weight (Graph : in out Part_Graph; A, B : String) is
   begin
      Graph.Weights.Exclude (Pair (A, B));
      if Graph.Neighbours.Contains (A) then
         Graph.Neighbours.Reference (A).Exclude (B);
      end if;
      if Graph.Neighbours.Contains (B) then
         Graph.Neighbours.Reference (B).Exclude (A);
      end if;
   end Drop_Weight;

   --  The part keyed Into takes in the part keyed From, and with it From's
   --  weights to every other part.
   procedure Join
     (Parts : in out Part_Maps.Map; Graph : in out Part_Graph;
      Into, From : String)
   is
      Moved : constant Text_Lists.Vector := Parts (From);
   begin
      Parts.Reference (Into).Append_Vector (Moved);
      Parts.Delete (From);
      if Graph.Neighbours.Contains (From) then
         declare
            Linked : constant Text_Lists.Set := Graph.Neighbours (From);
         begin
            for Other of Linked loop
               declare
                  Weight : constant Natural :=
                    Graph.Weights (Pair (From, Other));
               begin
                  Drop_Weight (Graph, From, Other);
                  if Other /= Into then
                     Add_Weight (Graph, Into, Other, Weight);
                  end if;
               end;
            end loop;
         end;
         Graph.Neighbours.Delete (From);
      end if;
   end Join;

   procedure Join_Pair
     (Parts : in out Part_Maps.Map; Graph : in out Part_Graph; A, B : String)
   is
   begin
      if A < B then
         Join (Parts, Graph, Into => A, From => B);
      else
         Join (Parts, Graph, Into => B, From => A);
      end if;
   end Join_Pair;

   function Split_Flat
     (G : Group; Weights : Links.Edge_Vectors.Vector;
      B : Budget := (others => <>)) return Group_Vectors.Vector
   is
      Parts  : Part_Maps.Map;
      Graph  : Part_Graph;
      Result : Group_Vectors.Vector;
      --  A stem joined by prefix to the part it went into.
      Owner  : Owner_Maps.Map;

      function Size (Key : String) return Natural is
        (Natural (Parts (Key).Length));

      function Part_Of (Stem : String) return String is
        (if Owner.Contains (Stem) then Owner (Stem) else Stem);
   begin
      for F of G.Files loop
         declare
            Stem : constant String := Stem_Of (To_String (F));
         begin
            if not Parts.Contains (Stem) then
               Parts.Insert (Stem, Text_Lists.Vectors.Empty_Vector);
            end if;
            Parts.Reference (Stem).Append (F);
         end;
      end loop;

      --  A stem joins the shortest stem it starts with at a `-` or `_`, when
      --  the two fit: `activity-search` goes with `activity`. Keys come in
      --  order, so a prefix is always seen before the stems it starts.
      declare
         Stems : Text_Lists.Vector;
      begin
         for C in Parts.Iterate loop
            Stems.Append (To_Unbounded_String (Part_Maps.Key (C)));
         end loop;
         for S of Stems loop
            declare
               Stem : constant String := To_String (S);
            begin
               for K in Stem'First + 1 .. Stem'Last loop
                  if Stem (K) in '-' | '_' then
                     declare
                        Prefix : constant String :=
                          Part_Of (Stem (Stem'First .. K - 1));
                     begin
                        if Parts.Contains (Prefix)
                          and then Size (Prefix) + Size (Stem) <= B.Max
                        then
                           Join (Parts, Graph, Into => Prefix, From => Stem);
                           Owner.Insert (Stem, Prefix);
                           exit;
                        end if;
                     end;
                  end if;
               end loop;
            end;
         end loop;
      end;

      --  The stem edges, each moved to the part its stems are in now.
      for E of Weights loop
         declare
            From : constant String := Part_Of (To_String (E.From));
            To   : constant String := Part_Of (To_String (E.To));
         begin
            if E.Weight > 0 and then From /= To and then Parts.Contains (From)
              and then Parts.Contains (To)
            then
               Add_Weight (Graph, From, To, E.Weight);
            end if;
         end;
      end loop;

      --  The heaviest edge first, while the two parts fit together. Parts
      --  only grow, so a pair that does not fit now never will, in this
      --  pass or the next: it is forgotten, and each pass is shorter.
      loop
         declare
            Best_Left   : Unbounded_String;
            Best_Right  : Unbounded_String;
            Best_Weight : Natural := 0;
            Too_Big     : Text_Lists.Vector;
         begin
            for C in Graph.Weights.Iterate loop
               declare
                  Left, Right : Unbounded_String;
               begin
                  Unpair (Weight_Maps.Key (C), Left, Right);
                  if Size (To_String (Left)) + Size (To_String (Right))
                    > B.Max
                  then
                     Too_Big.Append (To_Unbounded_String
                                       (Weight_Maps.Key (C)));
                  elsif Weight_Maps.Element (C) > Best_Weight then
                     Best_Left   := Left;
                     Best_Right  := Right;
                     Best_Weight := Weight_Maps.Element (C);
                  end if;
               end;
            end loop;
            for K of Too_Big loop
               declare
                  Left, Right : Unbounded_String;
               begin
                  Unpair (To_String (K), Left, Right);
                  Drop_Weight (Graph, To_String (Left), To_String (Right));
               end;
            end loop;
            exit when Best_Weight = 0;
            Join_Pair
              (Parts, Graph, To_String (Best_Left), To_String (Best_Right));
         end;
      end loop;

      --  A part still under the minimum joins its heaviest neighbour that
      --  it fits with, ties to the smaller key.
      declare
         Keys : Text_Lists.Vector;
      begin
         for C in Parts.Iterate loop
            Keys.Append (To_Unbounded_String (Part_Maps.Key (C)));
         end loop;
         for K of Keys loop
            declare
               Small       : constant String := To_String (K);
               Best        : Unbounded_String;
               Best_Weight : Natural := 0;
            begin
               if Parts.Contains (Small) and then Size (Small) < B.Min
                 and then Graph.Neighbours.Contains (Small)
               then
                  for Other of Graph.Neighbours (Small) loop
                     declare
                        Weight : constant Natural :=
                          Graph.Weights (Pair (Small, Other));
                     begin
                        if Size (Small) + Size (Other) <= B.Max
                          and then
                          (Weight > Best_Weight
                           or else (Weight = Best_Weight
                                    and then Weight > 0
                                    and then Other < To_String (Best)))
                        then
                           Best        := To_Unbounded_String (Other);
                           Best_Weight := Weight;
                        end if;
                     end;
                  end loop;
                  if Best_Weight > 0 then
                     Join_Pair (Parts, Graph, Small, To_String (Best));
                  end if;
               end if;
            end;
         end loop;
      end;

      --  The parts still under the minimum are packed together in key order,
      --  each pack within the maximum and keyed by its first part.
      declare
         Keys : Text_Lists.Vector;
         Into : Unbounded_String;
      begin
         for C in Parts.Iterate loop
            if Natural (Part_Maps.Element (C).Length) < B.Min then
               Keys.Append (To_Unbounded_String (Part_Maps.Key (C)));
            end if;
         end loop;
         for K in Keys.First_Index .. Keys.Last_Index loop
            declare
               Small : constant String := To_String (Keys (K));
            begin
               if Length (Into) > 0
                 and then Size (To_String (Into)) + Size (Small) <= B.Max
               then
                  Join (Parts, Graph, Into => To_String (Into), From => Small);
               else
                  Into := Keys (K);
               end if;
            end;
         end loop;
      end;

      for C in Parts.Iterate loop
         declare
            Files : Text_Lists.Vector := Part_Maps.Element (C);
         begin
            Text_Sorting.Sort (Files);
            Result.Append
              (Group'(Key   => G.Key & "#" & Part_Maps.Key (C),
                      Files => Files,
                      Flat  => False));
         end;
      end loop;
      return Result;
   end Split_Flat;

   ---------------------------------------------------------------------------
   --  The gate merge
   ---------------------------------------------------------------------------

   package Group_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Group);

   function To_Map (Groups : Group_Vectors.Vector) return Group_Maps.Map is
      Result : Group_Maps.Map;
   begin
      for G of Groups loop
         Result.Include (To_String (G.Key), G);
      end loop;
      return Result;
   end To_Map;

   function To_Sorted_Vector
     (Groups : Group_Maps.Map) return Group_Vectors.Vector
   is
      Result : Group_Vectors.Vector;
   begin
      for G of Groups loop
         declare
            Sorted : Group := G;
         begin
            Text_Sorting.Sort (Sorted.Files);
            Result.Append (Sorted);
         end;
      end loop;
      return Result;
   end To_Sorted_Vector;

   --  The first `/` segment of a key, its `#part` left out: the top-level
   --  folder a group sits in, "" for the root.
   function Top_Folder (Key : String) return String is
      Hash  : constant Natural := Ada.Strings.Fixed.Index (Key, "#");
      Plain : constant String :=
        (if Hash = 0 then Key else Key (Key'First .. Hash - 1));
      Slash : constant Natural := Ada.Strings.Fixed.Index (Plain, "/");
   begin
      return (if Slash = 0 then Plain else Plain (Plain'First .. Slash - 1));
   end Top_Folder;

   function Merge_Flagged
     (Groups : Group_Vectors.Vector; Verdicts : Gate.Verdict_Vectors.Vector;
      Edges  : Links.Edge_Vectors.Vector; B : Budget := (others => <>))
      return Group_Vectors.Vector
   is
      use type Gate.Status;

      Work    : Group_Maps.Map := To_Map (Groups);
      Keys    : Text_Lists.Vector;
      Flagged : Text_Lists.Set;
      --  A key merged away to the key it joined.
      Moved   : Owner_Maps.Map;

      function Home (Key : String) return String is
        (if Moved.Contains (Key) then Home (Moved (Key)) else Key);
   begin
      for V of Verdicts loop
         if V.State = Gate.Flagged then
            Flagged.Include (To_String (V.Cluster));
         end if;
      end loop;
      for C in Work.Iterate loop
         Keys.Append (To_Unbounded_String (Group_Maps.Key (C)));
      end loop;

      for K of Keys loop
         declare
            Key         : constant String := To_String (K);
            Best        : Unbounded_String;
            Best_Weight : Natural := 0;
         begin
            if Flagged.Contains (Key) then
               for E of Edges loop
                  declare
                     To : constant String := To_String (E.To);
                  begin
                     if To_String (E.From) = Key and then To /= Key
                       and then
                       (for some G of Groups => To_String (G.Key) = To)
                       and then Home (To) /= Key
                       and then Top_Folder (Home (To)) = Top_Folder (Key)
                       and then Natural (Work (Home (To)).Files.Length)
                         + Natural (Work (Key).Files.Length) <= B.Max
                       and then
                       (E.Weight > Best_Weight
                        or else (E.Weight = Best_Weight and then E.Weight > 0
                                 and then To < To_String (Best)))
                     then
                        Best        := E.To;
                        Best_Weight := E.Weight;
                     end if;
                  end;
               end loop;
               if Best_Weight > 0 then
                  declare
                     Target : constant String := Home (To_String (Best));
                  begin
                     if Target /= Key then
                        Work.Reference (Target).Files.Append_Vector
                          (Work (Key).Files);
                        Work.Delete (Key);
                        Moved.Insert (Key, Target);
                     end if;
                  end;
               end if;
            end if;
         end;
      end loop;
      return To_Sorted_Vector (Work);
   end Merge_Flagged;

   ---------------------------------------------------------------------------
   --  Tests
   ---------------------------------------------------------------------------

   function Folder_Of (Path : String) return String is
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
   begin
      return (if Slash = 0 then "" else Path (Path'First .. Slash - 1));
   end Folder_Of;

   --  The stem of a test file with its test marker taken off, as `Stem_Of`
   --  would give it for the file under test.
   function Test_Stem (Path : String) return String is
      Slash   : constant Natural :=
        Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
      First   : Positive := (if Slash = 0 then Path'First else Slash + 1);
      Last    : Natural  := Path'Last;
      Markers : constant array (Positive range <>) of Unbounded_String :=
        [To_Unbounded_String (".tests"), To_Unbounded_String ("_tests"),
         To_Unbounded_String ("-tests"), To_Unbounded_String (".test"),
         To_Unbounded_String ("_test"), To_Unbounded_String ("-test"),
         To_Unbounded_String (".spec"), To_Unbounded_String ("_spec"),
         To_Unbounded_String ("-spec"), To_Unbounded_String ("Tests"),
         To_Unbounded_String ("Test"), To_Unbounded_String ("Spec"),
         To_Unbounded_String ("_SUITE")];
   begin
      if Last - First + 1 > 5
        and then Path (First .. First + 4) in "test_" | "Test_"
      then
         First := First + 5;
      end if;
      declare
         Dot : constant Natural :=
           Ada.Strings.Fixed.Index
             (Path (First .. Last), ".", Ada.Strings.Backward);
      begin
         if Dot > First then
            Last := Dot - 1;
         end if;
      end;
      for M of Markers loop
         declare
            Marker : constant String := To_String (M);
         begin
            if Last - First + 1 > Marker'Length
              and then Path (Last - Marker'Length + 1 .. Last) = Marker
            then
               Last := Last - Marker'Length;
               exit;
            end if;
         end;
      end loop;
      return Stem_Of (Path (First .. Last));
   end Test_Stem;

   --  How many leading `/` segments two keys share.
   function Shared_Segments (A, B : String) return Natural is
      Result : Natural := 0;
      K      : Natural := 0;
   begin
      if A = "" or else B = "" then
         return 0;
      end if;
      loop
         if K = A'Length or else K = B'Length then
            if (K = A'Length or else A (A'First + K) = '/')
              and then (K = B'Length or else B (B'First + K) = '/')
            then
               Result := Result + 1;
            end if;
            return Result;
         end if;
         exit when A (A'First + K) /= B (B'First + K);
         if A (A'First + K) = '/' then
            Result := Result + 1;
         end if;
         K := K + 1;
      end loop;
      return Result;
   end Shared_Segments;

   function Without_Part (Key : String) return String is
      Hash : constant Natural := Ada.Strings.Fixed.Index (Key, "#");
   begin
      return (if Hash = 0 then Key else Key (Key'First .. Hash - 1));
   end Without_Part;

   --  A stem to every `<folder> NUL <group key>` that holds a file with it.
   package Holder_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Text_Lists.Set, "<", Text_Lists.Sets."=");

   function Without_Chains
     (Folder : String; Chains : Text_Lists.Vector; Mark : String)
      return String
   is
      Result : Unbounded_String := To_Unbounded_String ("/" & Folder & "/");
   begin
      for C of Chains loop
         declare
            Chain : constant String := "/" & To_String (C) & "/";
         begin
            if Chain'Length > 2 then
               loop
                  declare
                     At_C : constant Natural :=
                       Ada.Strings.Fixed.Index (To_String (Result), Chain);
                  begin
                     exit when At_C = 0;
                     Replace_Slice
                       (Result, At_C, At_C + Chain'Length - 1,
                        "/" & Mark & "/");
                  end;
               end loop;
            end if;
         end;
      end loop;
      declare
         Text : constant String := To_String (Result);
      begin
         return
           (if Text'Length <= 2 then ""
            else Text (Text'First + 1 .. Text'Last - 1));
      end;
   end Without_Chains;

   function Attach_Tests
     (Groups      : Group_Vectors.Vector; Tests : Text_Lists.Vector;
      Refs_Target : Path_To_Key.Map;
      Chains      : Text_Lists.Vector := Text_Lists.Vectors.Empty_Vector)
      return Group_Vectors.Vector
   is
      Work      : Group_Maps.Map := To_Map (Groups);
      By_Stem   : Holder_Maps.Map;
      --  `<folder without chains> NUL <stem>` to the keys of the groups
      --  holding such a file.
      By_Mirror : Holder_Maps.Map;

      --  The one group of the test's mirror, "" when none or several.
      function Mirror (Folder, Stem : String) return String is
         Slot : constant String :=
           Without_Chains (Folder, Chains, "*") & Pair_Separator & Stem;
      begin
         if Chains.Is_Empty or else not By_Mirror.Contains (Slot)
           or else Natural (By_Mirror (Slot).Length) /= 1
         then
            return "";
         end if;
         return By_Mirror (Slot).First_Element;
      end Mirror;
      Unmatched : Keyed_File_Vectors.Vector;

      --  The group of the file the test is named for: the holder whose folder
      --  shares the most leading segments with the test's, ties to the
      --  smaller key; with none sharing a segment, only a single group
      --  counts. "" when there is none.
      function By_Name (Folder, Stem : String) return String is
         Best        : Integer := -1;
         Best_Key    : Unbounded_String;
         Keys        : Text_Lists.Set;
      begin
         if not By_Stem.Contains (Stem) then
            return "";
         end if;
         for Holder of By_Stem (Stem) loop
            declare
               Split  : constant Natural :=
                 Ada.Strings.Fixed.Index (Holder, [1 => Pair_Separator]);
               Where  : constant String :=
                 Holder (Holder'First .. Split - 1);
               Key    : constant String := Holder (Split + 1 .. Holder'Last);
               Shared : constant Natural := Shared_Segments (Where, Folder);
            begin
               Keys.Include (Key);
               if Shared > Best
                 or else (Shared = Best and then Key < To_String (Best_Key))
               then
                  Best     := Shared;
                  Best_Key := To_Unbounded_String (Key);
               end if;
            end;
         end loop;
         if Best > 0 or else Natural (Keys.Length) = 1 then
            return To_String (Best_Key);
         end if;
         return "";
      end By_Name;
   begin
      for C in Work.Iterate loop
         for F of Group_Maps.Element (C).Files loop
            declare
               Path : constant String := To_String (F);
               Stem : constant String := Stem_Of (Path);
            begin
               if not By_Stem.Contains (Stem) then
                  By_Stem.Insert (Stem, Text_Lists.Sets.Empty_Set);
               end if;
               By_Stem.Reference (Stem).Include
                 (Folder_Of (Path) & Pair_Separator & Group_Maps.Key (C));
               declare
                  Slot : constant String :=
                    Without_Chains (Folder_Of (Path), Chains, "*")
                    & Pair_Separator & Stem;
               begin
                  if not By_Mirror.Contains (Slot) then
                     By_Mirror.Insert (Slot, Text_Lists.Sets.Empty_Set);
                  end if;
                  By_Mirror.Reference (Slot).Include (Group_Maps.Key (C));
               end;
            end;
         end loop;
      end loop;

      for T of Tests loop
         declare
            Path   : constant String := To_String (T);
            Folder : constant String := Folder_Of (Path);
            Mirrored : constant String := Mirror (Folder, Test_Stem (Path));
            Named  : constant String :=
              (if Mirrored /= "" then Mirrored
               else By_Name (Folder, Test_Stem (Path)));
            Target : Unbounded_String;
            Found  : Boolean := False;
         begin
            if Named /= "" then
               Target := To_Unbounded_String (Named);
               Found  := True;
            elsif Refs_Target.Contains (Path)
              and then Work.Contains (Refs_Target (Path))
            then
               Target := To_Unbounded_String (Refs_Target (Path));
               Found  := True;
            else
               declare
                  Best : Natural := 0;
               begin
                  for G of Groups loop
                     declare
                        Key    : constant String := To_String (G.Key);
                        Shared : constant Natural :=
                          Shared_Segments (Without_Part (Key), Folder);
                     begin
                        if Shared > Best
                          or else (Shared = Best and then Shared > 0
                                   and then Key < To_String (Target))
                        then
                           Best   := Shared;
                           Target := G.Key;
                           Found  := True;
                        end if;
                     end;
                  end loop;
               end;
            end if;

            if Found then
               Work.Reference (To_String (Target)).Files.Append (T);
            else
               Unmatched.Append
                 (Keyed_File'(Path => T,
                              Key  => To_Unbounded_String (Folder)));
            end if;
         end;
      end loop;

      --  Tests that match nothing are cut and packed by their folders like
      --  sources, so a folder of fixtures is not a cluster per file, and a
      --  flat folder of them is split by stem.
      declare
         Cut_Tests : Group_Vectors.Vector;
      begin
         for G of Cut (Unmatched) loop
            if G.Flat then
               Cut_Tests.Append_Vector
                 (Split_Flat (G, Links.Edge_Vectors.Empty_Vector));
            else
               Cut_Tests.Append (G);
            end if;
         end loop;
         for G of Cut_Tests loop
            declare
               Key : constant String := To_String (G.Key);
            begin
               if Work.Contains (Key) then
                  Work.Reference (Key).Files.Append_Vector (G.Files);
               else
                  Work.Insert (Key, (Key => G.Key, Files => G.Files,
                                     Flat => False));
               end if;
            end;
         end loop;
      end;
      return To_Sorted_Vector (Work);
   end Attach_Tests;

   ---------------------------------------------------------------------------
   --  Coverage
   ---------------------------------------------------------------------------

   package Count_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   function Counts (Groups : Group_Vectors.Vector) return Count_Maps.Map is
      Result : Count_Maps.Map;
   begin
      for G of Groups loop
         for F of G.Files loop
            declare
               Path : constant String := To_String (F);
            begin
               if Result.Contains (Path) then
                  Result.Replace (Path, Result (Path) + 1);
               else
                  Result.Insert (Path, 1);
               end if;
            end;
         end loop;
      end loop;
      return Result;
   end Counts;

   function Uncovered
     (Groups : Group_Vectors.Vector; All_Files : Text_Lists.Vector)
      return Text_Lists.Vector
   is
      Held    : constant Count_Maps.Map := Counts (Groups);
      Missing : Text_Lists.Set;
      Result  : Text_Lists.Vector;
   begin
      for F of All_Files loop
         if not Held.Contains (To_String (F)) then
            Missing.Include (To_String (F));
         end if;
      end loop;
      for Path of Missing loop
         Result.Append (To_Unbounded_String (Path));
      end loop;
      return Result;
   end Uncovered;

   function Duplicated
     (Groups : Group_Vectors.Vector) return Text_Lists.Vector
   is
      Result : Text_Lists.Vector;
   begin
      for C in Counts (Groups).Iterate loop
         if Count_Maps.Element (C) > 1 then
            Result.Append (To_Unbounded_String (Count_Maps.Key (C)));
         end if;
      end loop;
      return Result;
   end Duplicated;

   function Check_Coverage
     (Groups : Group_Vectors.Vector; All_Files : Text_Lists.Vector)
      return Coverage
   is
      Result : Coverage :=
        (Ok         => True,
         Uncovered  => Uncovered (Groups, All_Files),
         Duplicated => Duplicated (Groups));
   begin
      Result.Ok :=
        Result.Uncovered.Is_Empty and then Result.Duplicated.Is_Empty;
      return Result;
   end Check_Coverage;

   ---------------------------------------------------------------------------
   --  What a cluster records
   ---------------------------------------------------------------------------

   type Ranked is record
      Name  : Unbounded_String;
      Score : Natural;
   end record;

   function Ranked_Before (L, R : Ranked) return Boolean is
     (L.Score > R.Score or else (L.Score = R.Score and then L.Name < R.Name));

   package Ranked_Vectors is new Ada.Containers.Vectors (Positive, Ranked);
   package Ranked_Sorting is new Ranked_Vectors.Generic_Sorting
     (Ranked_Before);

   --  The first `Limit` names of `Scores`, highest score first, ties by name.
   function Top
     (Scores : Count_Maps.Map; Limit : Positive) return Text_Lists.Vector
   is
      All_Ranked : Ranked_Vectors.Vector;
      Result     : Text_Lists.Vector;
   begin
      for C in Scores.Iterate loop
         All_Ranked.Append
           (Ranked'(Name  => To_Unbounded_String (Count_Maps.Key (C)),
                    Score => Count_Maps.Element (C)));
      end loop;
      Ranked_Sorting.Sort (All_Ranked);
      for R of All_Ranked loop
         exit when Natural (Result.Length) = Limit;
         Result.Append (R.Name);
      end loop;
      return Result;
   end Top;

   package Referrer_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Text_Lists.Set, "<", Text_Lists.Sets."=");

   function Entry_Symbols
     (Key : String; Edges : Links.Edge_Vectors.Vector)
      return Text_Lists.Vector
   is
      Referrers : Referrer_Maps.Map;
      Scores    : Count_Maps.Map;
   begin
      for E of Edges loop
         if To_String (E.To) = Key and then To_String (E.From) /= Key then
            for S of E.Symbols loop
               declare
                  Name : constant String := To_String (S);
               begin
                  if not Referrers.Contains (Name) then
                     Referrers.Insert (Name, Text_Lists.Sets.Empty_Set);
                  end if;
                  Referrers (Name).Include (To_String (E.From));
               end;
            end loop;
         end if;
      end loop;
      for C in Referrers.Iterate loop
         Scores.Insert
           (Referrer_Maps.Key (C),
            Natural (Referrer_Maps.Element (C).Length));
      end loop;
      return Top (Scores, 5);
   end Entry_Symbols;

   function Outside_References
     (Refs    : in out Ports.Byte_Source.Source'Class;
      Key     :        String;
      Symbols :        Text_Lists.Vector;
      Owner   :        Path_To_Key.Map) return Path_Counts.Map
   is
      Result : Path_Counts.Map;
   begin
      for Symbol of Symbols loop
         declare
            Definers : Text_Lists.Set;
            Outside  : Natural := 0;
         begin
            for R of Core.Refs.Find (Refs, To_String (Symbol)) loop
               declare
                  Path      : constant String :=
                    Links.Path_Of (To_String (R.Site));
                  Direction : constant String := To_String (R.Dir);
                  Place     : constant Path_To_Key.Cursor := Owner.Find (Path);
               begin
                  if Path_To_Key.Has_Element (Place) then
                     if Path_To_Key.Element (Place) = Key then
                        if Direction = "def" then
                           Definers.Include (Path);
                        end if;
                     elsif Direction = "ref" then
                        Outside := Outside + 1;
                     end if;
                  end if;
               end;
            end loop;
            if Outside > 0 then
               for Path of Definers loop
                  if Result.Contains (Path) then
                     Result.Replace (Path, Result (Path) + Outside);
                  else
                     Result.Insert (Path, Outside);
                  end if;
               end loop;
            end if;
         end;
      end loop;
      return Result;
   end Outside_References;

   function Related
     (Key : String; Edges : Links.Edge_Vectors.Vector)
      return Text_Lists.Vector
   is
      Weights : Count_Maps.Map;
   begin
      for E of Edges loop
         if To_String (E.From) = Key and then To_String (E.To) /= Key then
            declare
               Target : constant String := To_String (E.To);
            begin
               if Weights.Contains (Target) then
                  Weights.Replace (Target, Weights (Target) + E.Weight);
               else
                  Weights.Insert (Target, E.Weight);
               end if;
            end;
         end if;
      end loop;
      return Top (Weights, 3);
   end Related;

end Synapse.Core.Clustering;
