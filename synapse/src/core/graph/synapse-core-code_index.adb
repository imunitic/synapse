with Ada.Characters.Handling;
with Ada.Containers;
with Ada.Characters.Latin_1;
with Ada.Exceptions;
with Ada.Strings.Fixed;

with Synapse.Core.Clustering;
with Synapse.Core.Decimal_Image;
with Synapse.Core.JSON;

package body Synapse.Core.Code_Index is

   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;
   use type JSON.Member_Array;

   package Text_Sorting is new Text_Lists.Vectors.Generic_Sorting;

   function Key_Before (L, R : Cluster) return Boolean is (L.Key < R.Key);

   package Cluster_Sorting is new Cluster_Vectors.Generic_Sorting (Key_Before);

   function Area_Before (L, R : Area) return Boolean is (L.Key < R.Key);

   package Area_Sorting is new Area_Vectors.Generic_Sorting (Area_Before);

   ---------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------

   function Sorted (List : Text_Lists.Vector) return Text_Lists.Vector is
      Copy : Text_Lists.Vector := List;
   begin
      Text_Sorting.Sort (Copy);
      return Copy;
   end Sorted;

   function Text (S : Unbounded_String) return JSON.Value is
     (JSON.Make_String (To_String (S)));

   function List_Value (List : Text_Lists.Vector) return JSON.Value is
      Ordered : constant Text_Lists.Vector := Sorted (List);
      Items   : JSON.Value_Array (1 .. Natural (Ordered.Length));
   begin
      for K in Items'Range loop
         Items (K) := Text (Ordered (K));
      end loop;
      return JSON.Make_Array (Items);
   end List_Value;

   --  A list whose order means something, written as it is.
   function Ordered_Value (List : Text_Lists.Vector) return JSON.Value is
      Items : JSON.Value_Array (1 .. Natural (List.Length));
   begin
      for K in Items'Range loop
         Items (K) := Text (List (K));
      end loop;
      return JSON.Make_Array (Items);
   end Ordered_Value;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     ((Key => To_Unbounded_String (Key), Item => Item));

   function Cluster_Value (C : Cluster) return JSON.Value is
     (JSON.Make_Object
        ([Member ("key", Text (C.Key)), Member ("folder", Text (C.Folder)),
          Member ("namespace", Text (C.Namespace)),
          Member ("name", Text (C.Name)),
          Member ("files", List_Value (C.Files)),
          Member ("words", Ordered_Value (C.Words)),
          Member ("entry_symbols", List_Value (C.Entry_Symbols)),
          Member ("related", List_Value (C.Related)),
          Member ("reading_set", Ordered_Value (C.Reading_Set)),
          Member ("area", Text (C.Area))]));

   function Area_Value (A : Area) return JSON.Value is
     (JSON.Make_Object
        ([Member ("key", Text (A.Key)), Member ("folder", Text (A.Folder)),
          Member ("name", Text (A.Name)),
          Member ("parent", Text (A.Parent)),
          Member ("children", List_Value (A.Children)),
          Member ("clusters", List_Value (A.Clusters)),
          Member
            ("file_count",
             JSON.Make_Integer (Long_Long_Integer (A.File_Count))),
          Member ("words", Ordered_Value (A.Words)),
          Member ("entry_symbols", List_Value (A.Entry_Symbols)),
          Member ("related", List_Value (A.Related))]));

   function To_JSON (I : Index) return String is
      Ordered : Cluster_Vectors.Vector := I.Clusters;
      Areas   : Area_Vectors.Vector    := I.Areas;
   begin
      Cluster_Sorting.Sort (Ordered);
      Area_Sorting.Sort (Areas);
      declare
         Items      : JSON.Value_Array (1 .. Natural (Ordered.Length));
         Area_Items : JSON.Value_Array (1 .. Natural (Areas.Length));
      begin
         for K in Items'Range loop
            Items (K) := Cluster_Value (Ordered (K));
         end loop;
         for K in Area_Items'Range loop
            Area_Items (K) := Area_Value (Areas (K));
         end loop;
         return
           JSON.To_String
             (JSON.Make_Object
                ([Member ("version", JSON.Make_Integer (2)),
                  Member ("repo", Text (I.Repo)),
                  Member ("branch", Text (I.Branch)),
                  Member ("remote", Text (I.Remote)),
                  Member ("head", Text (I.Head)),
                  Member ("root", Text (I.Root)),
                  Member ("boilerplate", Ordered_Value (I.Boilerplate)),
                  Member ("areas", JSON.Make_Array (Area_Items)),
                  Member ("clusters", JSON.Make_Array (Items))]));
      end;
   end To_JSON;

   ---------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------

   --  Raised with the refusal as its message, and caught in From_JSON alone.
   Refused : exception;

   procedure Refuse (Where, Why : String) with No_Return is
   begin
      Ada.Exceptions.Raise_Exception (Refused'Identity, Where & ": " & Why);
   end Refuse;

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   function Path (Prefix, Key : String) return String is
     (if Prefix = "" then Key else Prefix & "." & Key);

   function Required
     (Object : JSON.Value; Prefix, Key : String) return JSON.Value
   is
   begin
      if not JSON.Has_Member (Object, Key) then
         Refuse (Path (Prefix, Key), "missing");
      end if;
      return JSON.Member_Value (Object, Key);
   end Required;

   function String_Member
     (Object : JSON.Value; Prefix, Key : String) return Unbounded_String
   is
      V : constant JSON.Value := Required (Object, Prefix, Key);
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_String then
         Refuse (Path (Prefix, Key), "expected a string");
      end if;
      return To_Unbounded_String (JSON.As_String (V));
   end String_Member;

   function List_Member
     (Object : JSON.Value; Prefix, Key : String) return Text_Lists.Vector
   is
      V    : constant JSON.Value := Required (Object, Prefix, Key);
      List : Text_Lists.Vector;
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_Array then
         Refuse (Path (Prefix, Key), "expected an array of strings");
      end if;
      for K in 1 .. JSON.Length (V) loop
         declare
            Item : constant JSON.Value := JSON.Element (V, K);
         begin
            if JSON.Kind_Of (Item) /= JSON.JSON_String then
               Refuse (Path (Prefix, Key), "expected an array of strings");
            end if;
            List.Append (To_Unbounded_String (JSON.As_String (Item)));
         end;
      end loop;
      return List;
   end List_Member;

   function Read_Cluster (V : JSON.Value; Prefix : String) return Cluster is
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_Object then
         Refuse (Prefix, "expected an object");
      end if;
      return
        (Key           => String_Member (V, Prefix, "key"),
         Folder        => String_Member (V, Prefix, "folder"),
         Namespace     => String_Member (V, Prefix, "namespace"),
         Name          => String_Member (V, Prefix, "name"),
         Files         => List_Member (V, Prefix, "files"),
         Words         => List_Member (V, Prefix, "words"),
         Entry_Symbols => List_Member (V, Prefix, "entry_symbols"),
         Related       => List_Member (V, Prefix, "related"),
         Reading_Set   => List_Member (V, Prefix, "reading_set"),
         Area          => String_Member (V, Prefix, "area"));
   end Read_Cluster;

   function Natural_Member
     (Object : JSON.Value; Prefix, Key : String) return Natural
   is
      V : constant JSON.Value := Required (Object, Prefix, Key);
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_Integer
        or else JSON.As_Integer (V)
                  not in 0 .. Long_Long_Integer (Natural'Last)
      then
         Refuse (Path (Prefix, Key), "expected a non-negative integer");
      end if;
      return Natural (JSON.As_Integer (V));
   end Natural_Member;

   function Read_Area (V : JSON.Value; Prefix : String) return Area is
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_Object then
         Refuse (Prefix, "expected an object");
      end if;
      return
        (Key           => String_Member (V, Prefix, "key"),
         Folder        => String_Member (V, Prefix, "folder"),
         Name          => String_Member (V, Prefix, "name"),
         Parent        => String_Member (V, Prefix, "parent"),
         Children      => List_Member (V, Prefix, "children"),
         Clusters      => List_Member (V, Prefix, "clusters"),
         File_Count    => Natural_Member (V, Prefix, "file_count"),
         Words         => List_Member (V, Prefix, "words"),
         Entry_Symbols => List_Member (V, Prefix, "entry_symbols"),
         Related       => List_Member (V, Prefix, "related"));
   end Read_Area;

   function Read_Index (Document : JSON.Value) return Index is
      Result : Index;
   begin
      if JSON.Kind_Of (Document) /= JSON.JSON_Object then
         Refuse ("document", "expected an object");
      end if;
      declare
         Version : constant JSON.Value := Required (Document, "", "version");
      begin
         if JSON.Kind_Of (Version) /= JSON.JSON_Integer
           or else JSON.As_Integer (Version) /= 2
         then
            Refuse ("version", "expected 2");
         end if;
      end;
      Result.Repo := String_Member (Document, "", "repo");
      Result.Branch := String_Member (Document, "", "branch");
      Result.Remote := String_Member (Document, "", "remote");
      Result.Head := String_Member (Document, "", "head");
      --  Optional: an index written before "root" existed reads with "".
      if JSON.Has_Member (Document, "root") then
         Result.Root := String_Member (Document, "", "root");
      end if;
      Result.Boilerplate := List_Member (Document, "", "boilerplate");
      declare
         Areas : constant JSON.Value := Required (Document, "", "areas");
      begin
         if JSON.Kind_Of (Areas) /= JSON.JSON_Array then
            Refuse ("areas", "expected an array");
         end if;
         for K in 1 .. JSON.Length (Areas) loop
            Result.Areas.Append
              (Read_Area
                 (JSON.Element (Areas, K), "areas[" & Image (K - 1) & "]"));
         end loop;
      end;
      declare
         Clusters : constant JSON.Value :=
           Required (Document, "", "clusters");
      begin
         if JSON.Kind_Of (Clusters) /= JSON.JSON_Array then
            Refuse ("clusters", "expected an array");
         end if;
         for K in 1 .. JSON.Length (Clusters) loop
            Result.Clusters.Append
              (Read_Cluster
                 (JSON.Element (Clusters, K),
                  "clusters[" & Image (K - 1) & "]"));
         end loop;
      end;
      return Result;
   end Read_Index;

   function From_JSON (Text : String) return Index_Results.Result is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      if not Parsed.Ok then
         return
           Index_Results.Failure
             (To_Unbounded_String
                ("document: not valid JSON at byte " & Image (Parsed.Offset)));
      end if;
      return Index_Results.Success (Read_Index (Parsed.Item));
   exception
      when E : Refused =>
         return
           Index_Results.Failure
             (To_Unbounded_String (Ada.Exceptions.Exception_Message (E)));
   end From_JSON;

   ---------------------------------------------------------------------------
   --  Lookup and naming
   ---------------------------------------------------------------------------

   function Cluster_Of (I : Index; Path : String) return Natural is
   begin
      for K in 1 .. Natural (I.Clusters.Length) loop
         for F of I.Clusters (K).Files loop
            if To_String (F) = Path then
               return K;
            end if;
         end loop;
      end loop;
      return 0;
   end Cluster_Of;

   function Find (I : Index; Name : String) return Natural is
      Key : constant String :=
        (if Name in "." | Root_Name then "" else Name);
   begin
      for K in 1 .. Natural (I.Clusters.Length) loop
         if To_String (I.Clusters (K).Key) = Key then
            return K;
         end if;
      end loop;
      declare
         Holding : constant Natural := Cluster_Of (I, Name);
         Found   : Natural          := 0;
      begin
         if Holding > 0 then
            return Holding;
         end if;
         for K in 1 .. Natural (I.Clusters.Length) loop
            if To_String (I.Clusters (K).Name) = Name
              or else To_String (I.Clusters (K).Folder) = Name
            then
               if Found > 0 then
                  return 0;
               end if;
               Found := K;
            end if;
         end loop;
         return Found;
      end;
   end Find;

   function Area_Of (I : Index; Cluster_Key : String) return Natural is
   begin
      for K in 1 .. Natural (I.Areas.Length) loop
         if I.Areas (K).Children.Is_Empty
           and then I.Areas (K).Clusters.Contains
                      (To_Unbounded_String (Cluster_Key))
         then
            return K;
         end if;
      end loop;
      return 0;
   end Area_Of;

   function Area_Chain
     (I : Index; Cluster_Key : String) return Position_Lists.Vector
   is
      Result : Position_Lists.Vector;
      At_K   : Natural := Area_Of (I, Cluster_Key);
   begin
      --  From the deepest area up its parents, then reversed.
      while At_K /= 0 loop
         Result.Prepend (At_K);
         declare
            Parent : constant Unbounded_String := I.Areas (At_K).Parent;
         begin
            At_K := 0;
            if Length (Parent) > 0 then
               for K in 1 .. Natural (I.Areas.Length) loop
                  if I.Areas (K).Key = Parent then
                     At_K := K;
                     exit;
                  end if;
               end loop;
            end if;
         end;
      end loop;
      return Result;
   end Area_Chain;

   function Find_Area (I : Index; Name : String) return Natural is
      Key   : constant String := (if Name = Root_Name then "" else Name);
      Found : Natural         := 0;
   begin
      for K in 1 .. Natural (I.Areas.Length) loop
         if To_String (I.Areas (K).Key) = Key then
            return K;
         end if;
      end loop;
      for K in 1 .. Natural (I.Areas.Length) loop
         if To_String (I.Areas (K).Name) = Name
           or else To_String (I.Areas (K).Folder) = Name
         then
            if Found > 0 then
               return 0;
            end if;
            Found := K;
         end if;
      end loop;
      return Found;
   end Find_Area;

   --  Folder with a chain at its end taken off, as often as one is there.
   function Before_Chains
     (Folder : String; Chains : Text_Lists.Vector) return String
   is
   begin
      for C of Chains loop
         declare
            Chain : constant String := To_String (C);
         begin
            if Chain /= "" then
               if Folder = Chain then
                  return "";
               elsif Folder'Length > Chain'Length
                 and then Folder (Folder'Last - Chain'Length + 1 .. Folder'Last)
                   = Chain
                 and then Folder (Folder'Last - Chain'Length) = '/'
               then
                  return
                    Before_Chains
                      (Folder (Folder'First .. Folder'Last - Chain'Length - 1),
                       Chains);
               end if;
            end if;
         end;
      end loop;
      return Folder;
   end Before_Chains;

   function Folder_Name
     (Key    : String;
      Chains : Text_Lists.Vector := Text_Lists.Vectors.Empty_Vector)
      return String
   is
      Hash  : constant Natural := Ada.Strings.Fixed.Index (Key, "#");
      Base  : constant String :=
        Before_Chains
          ((if Hash = 0 then Key else Key (Key'First .. Hash - 1)), Chains);
      Slash : constant Natural :=
        Ada.Strings.Fixed.Index (Base, "/", Ada.Strings.Backward);
      Last  : constant String :=
        (if Base = "" then Root_Name
         elsif Slash = 0 then Base
         else Base (Slash + 1 .. Base'Last));
   begin
      if Hash = 0 then
         return Last;
      end if;
      return Last & " (" & Key (Hash + 1 .. Key'Last) & ")";
   end Folder_Name;

   ---------------------------------------------------------------------------
   --  The cluster map
   ---------------------------------------------------------------------------

   --  The namespace as a lower-case path: `.`, `::` and `\` become `/`.
   function Namespace_Path (Namespace : String) return String is
      Result : Unbounded_String;
      K      : Positive := Namespace'First;
   begin
      while K <= Namespace'Last loop
         if Namespace (K) = ':' and then K < Namespace'Last
           and then Namespace (K + 1) = ':'
         then
            Append (Result, '/');
            K := K + 2;
         else
            Append
              (Result,
               (if Namespace (K) in '.' | '\' then '/'
                else Ada.Characters.Handling.To_Lower (Namespace (K))));
            K := K + 1;
         end if;
      end loop;
      return To_String (Result);
   end Namespace_Path;

   --  True when the namespace, as a path, is the folder or its last
   --  segments.
   function Matches_Folder (Namespace, Folder : String) return Boolean is
      Wanted : constant String := Namespace_Path (Namespace);
      Have   : constant String := Ada.Characters.Handling.To_Lower (Folder);
   begin
      if Wanted'Length > Have'Length then
         return False;
      elsif Wanted'Length = Have'Length then
         return Wanted = Have;
      end if;
      return
        Have (Have'Last - Wanted'Length + 1 .. Have'Last) = Wanted
        and then Have (Have'Last - Wanted'Length) = '/';
   end Matches_Folder;

   --  Folder as the map shows it: each boilerplate chain as `...`.
   function Shown_Folder
     (Folder : String; Chains : Text_Lists.Vector) return String is
     (Clustering.Without_Chains (Folder, Chains, "..."));

   --  The deepest folder all of C's files share once their chains are
   --  shown as `...`, so `src/main/java/a/b` and `src/test/java/a/b` share
   --  `src/.../a/b`; "" when they share none.
   function Display_Folder
     (C : Cluster; Chains : Text_Lists.Vector) return String
   is
      Common : Unbounded_String;
      First  : Boolean := True;
   begin
      if Chains.Is_Empty then
         return To_String (C.Folder);
      end if;
      for F of C.Files loop
         declare
            Path   : constant String := To_String (F);
            Slash  : constant Natural :=
              Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
            Folder : constant String :=
              (if Slash = 0 then ""
               else Shown_Folder (Path (Path'First .. Slash - 1), Chains));
         begin
            if First then
               Common := To_Unbounded_String (Folder);
               First  := False;
            else
               declare
                  Have : constant String := To_String (Common);
                  Kept : Natural := 0;
               begin
                  --  The longest run of whole segments the two start with.
                  for K in 0 .. Natural'Min (Have'Length, Folder'Length) loop
                     declare
                        End_Have : constant Boolean :=
                          K = Have'Length
                          or else Have (Have'First + K) = '/';
                        End_New  : constant Boolean :=
                          K = Folder'Length
                          or else Folder (Folder'First + K) = '/';
                     begin
                        if K > 0
                          and then Have (Have'First + K - 1)
                            /= Folder (Folder'First + K - 1)
                        then
                           exit;
                        end if;
                        if End_Have and then End_New then
                           Kept := K;
                        end if;
                     end;
                  end loop;
                  Common :=
                    To_Unbounded_String (Have (Have'First .. Have'First + Kept - 1));
               end;
            end if;
         end;
      end loop;
      return To_String (Common);
   end Display_Folder;

   function Where (C : Cluster; Chains : Text_Lists.Vector) return String is
      Folders : Text_Lists.Set;
      Shown   : Natural := 0;
      Result  : Unbounded_String;
      Display : constant String := Display_Folder (C, Chains);
   begin
      if Display /= "" then
         return Display & "/";
      end if;
      for F of C.Files loop
         declare
            Path  : constant String := To_String (F);
            Slash : constant Natural :=
              Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
         begin
            Folders.Include
              (if Slash = 0 then "./"
               else Shown_Folder (Path (Path'First .. Slash - 1), Chains)
                    & "/");
         end;
      end loop;
      for Folder of Folders loop
         exit when Shown = 3;
         if Shown > 0 then
            Append (Result, ", ");
         end if;
         Append (Result, Folder);
         Shown := Shown + 1;
      end loop;
      if Natural (Folders.Length) > Shown then
         Append
           (Result,
            " +" & Image (Natural (Folders.Length) - Shown) & " more folders");
      end if;
      return To_String (Result);
   end Where;

   function Name_Of (C : Cluster) return String is
     (if Length (C.Name) > 0 then To_String (C.Name)
      else Folder_Name (To_String (C.Key)));

   --  Items joined by ", ", each through Shown.
   function Joined
     (Items : Text_Lists.Vector;
      Shown : access function (Item : String) return String := null)
      return String
   is
      Result : Unbounded_String;
   begin
      for Item of Items loop
         if Length (Result) > 0 then
            Append (Result, ", ");
         end if;
         Append
           (Result,
            (if Shown = null then To_String (Item)
             else Shown (To_String (Item))));
      end loop;
      return To_String (Result);
   end Joined;

   function Map_Line (I : Index; C : Cluster) return String is
      Line : Unbounded_String :=
        To_Unbounded_String
          ("- " & Name_Of (C) & " -- " & Where (C, I.Boilerplate));

      --  A related cluster by the name it has in this index.
      function Named (Key : String) return String is
      begin
         for Other of I.Clusters loop
            if To_String (Other.Key) = Key then
               return Name_Of (Other);
            end if;
         end loop;
         return Folder_Name (Key, I.Boilerplate);
      end Named;
   begin
      if Length (C.Namespace) > 0
        and then not Matches_Folder
          (To_String (C.Namespace), Display_Folder (C, I.Boilerplate))
      then
         Append (Line, " (namespace " & To_String (C.Namespace) & ")");
      end if;
      if not C.Words.Is_Empty then
         Append (Line, " | words: " & Joined (C.Words));
      end if;
      if not C.Entry_Symbols.Is_Empty then
         Append (Line, " | entry: " & Joined (C.Entry_Symbols));
      end if;
      if not C.Related.Is_Empty then
         Append (Line, " | uses: " & Joined (C.Related, Named'Access));
      end if;
      return To_String (Line);
   end Map_Line;

   function Larger (L, R : Cluster) return Boolean is
     (Natural (L.Files.Length) > Natural (R.Files.Length)
      or else (Natural (L.Files.Length) = Natural (R.Files.Length)
               and then L.Key < R.Key));

   package Size_Sorting is new Cluster_Vectors.Generic_Sorting (Larger);

   function Render_Map (I : Index; Limit : Natural := 0) return String is
      LF      : constant Character := Ada.Characters.Latin_1.LF;
      Total   : constant Natural   := Natural (I.Clusters.Length);
      Ordered : Cluster_Vectors.Vector := I.Clusters;
      Result  : Unbounded_String;
   begin
      if Limit > 0 and then Total > Limit then
         Size_Sorting.Sort (Ordered);
         Ordered.Set_Length (Ada.Containers.Count_Type (Limit));
      end if;
      Cluster_Sorting.Sort (Ordered);
      Append
        (Result,
         "Code index for " & To_String (I.Repo) & "@" & To_String (I.Branch)
         & " (" & Image (Total) & " clusters):");
      for C of Ordered loop
         Append (Result, LF & Map_Line (I, C));
      end loop;
      if Natural (Ordered.Length) < Total then
         Append
           (Result,
            LF & "+" & Image (Total - Natural (Ordered.Length))
            & " smaller clusters; `synapse index map` lists them all.");
      end if;
      Append
        (Result,
         LF & "Inside a cluster, grep or use LSP on its files. "
         & "`synapse index lookup <path>` names a file's cluster; "
         & "`synapse index show <cluster>` lists what one holds; "
         & "`synapse callers <name>` gives call sites from the code cache.");
      return To_String (Result);
   end Render_Map;

   function Show (C : Cluster) return String is
      LF     : constant Character := Ada.Characters.Latin_1.LF;
      Result : Unbounded_String;

      procedure Field (Label, Value : String) is
      begin
         if Value /= "" then
            Append (Result, Label & ": " & Value & LF);
         end if;
      end Field;
   begin
      Field ("cluster", Name_Of (C));
      Append (Result, "key: " & To_String (C.Key) & LF);
      Field ("folder", To_String (C.Folder));
      Field ("namespace", To_String (C.Namespace));
      Field ("words", Joined (C.Words));
      Field ("entry symbols", Joined (C.Entry_Symbols));
      Field ("uses", Joined (C.Related));
      Field ("read first", Joined (C.Reading_Set));
      Append
        (Result, "files (" & Image (Natural (C.Files.Length)) & "):" & LF);
      for F of Sorted (C.Files) loop
         Append (Result, "  " & To_String (F) & LF);
      end loop;
      return To_String (Result);
   end Show;

   ---------------------------------------------------------------------------
   --  The area map
   ---------------------------------------------------------------------------

   function Area_Name (I : Index; A : Area) return String is
     (if Length (A.Name) > 0 then To_String (A.Name)
      else Folder_Name (To_String (A.Folder), I.Boilerplate));

   --  N and the noun, the noun in the plural unless N is 1.
   function Counted (N : Natural; Noun : String) return String is
     (Decimal_Image.Image (N) & " " & Noun & (if N = 1 then "" else "s"));

   function Area_Line (I : Index; A : Area) return String is
      Folder : constant String := To_String (A.Folder);
      Line   : Unbounded_String :=
        To_Unbounded_String
          ("- " & Area_Name (I, A) & " -- "
           & (if Folder = "" then "./"
              else Shown_Folder (Folder, I.Boilerplate) & "/")
           & " | " & Counted (Natural (A.Clusters.Length), "cluster") & ", "
           & Counted (A.File_Count, "file")
           & (if A.Children.Is_Empty then ""
              else " | " & Counted (Natural (A.Children.Length), "sub-area")));

      --  A related area by the name it has in this index.
      function Named (Key : String) return String is
      begin
         for Other of I.Areas loop
            if To_String (Other.Key) = Key then
               return Area_Name (I, Other);
            end if;
         end loop;
         return Folder_Name (Key, I.Boilerplate);
      end Named;
   begin
      if not A.Words.Is_Empty then
         Append (Line, " | words: " & Joined (A.Words));
      end if;
      if not A.Entry_Symbols.Is_Empty then
         Append (Line, " | entry: " & Joined (A.Entry_Symbols));
      end if;
      if not A.Related.Is_Empty then
         Append (Line, " | uses: " & Joined (A.Related, Named'Access));
      end if;
      return To_String (Line);
   end Area_Line;

   --  The number of top-level areas.
   function Top_Count (I : Index) return Natural is
      N : Natural := 0;
   begin
      for A of I.Areas loop
         if Length (A.Parent) = 0 then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Top_Count;

   function Render_Area_Map (I : Index) return String is
      LF      : constant Character := Ada.Characters.Latin_1.LF;
      Ordered : Area_Vectors.Vector := I.Areas;
      Result  : Unbounded_String;
   begin
      Area_Sorting.Sort (Ordered);
      Append
        (Result,
         "Code index for " & To_String (I.Repo) & "@" & To_String (I.Branch)
         & " (" & Decimal_Image.Image (Top_Count (I)) & " areas, "
         & Decimal_Image.Image (Natural (I.Clusters.Length))
         & " clusters):");
      for A of Ordered loop
         if Length (A.Parent) = 0 then
            Append (Result, LF & Area_Line (I, A));
         end if;
      end loop;
      Append
        (Result,
         LF & "Inside an area, `synapse index show <area>` lists its "
         & "sub-areas or its clusters and `synapse index show <cluster>` "
         & "the files of one; "
         & "`synapse index lookup <path>` names a file's cluster and area; "
         & "`synapse callers <name>` gives call sites from the code cache.");
      return To_String (Result);
   end Render_Area_Map;

   --  The sub-areas of A, in key order.
   function Sub_Areas_Of (I : Index; A : Area) return Area_Vectors.Vector is
      Result : Area_Vectors.Vector;
   begin
      for Other of I.Areas loop
         if A.Children.Contains (Other.Key) then
            Result.Append (Other);
         end if;
      end loop;
      Area_Sorting.Sort (Result);
      return Result;
   end Sub_Areas_Of;

   --  The clusters of A, in key order.
   function Clusters_Of (I : Index; A : Area) return Cluster_Vectors.Vector
   is
      Result : Cluster_Vectors.Vector;
   begin
      for C of I.Clusters loop
         if A.Clusters.Contains (C.Key) then
            Result.Append (C);
         end if;
      end loop;
      Cluster_Sorting.Sort (Result);
      return Result;
   end Clusters_Of;

   function Show_Area (I : Index; A : Area) return String is
      LF     : constant Character := Ada.Characters.Latin_1.LF;
      Result : Unbounded_String := To_Unbounded_String (Area_Line (I, A) & LF);
   begin
      if A.Children.Is_Empty then
         for C of Clusters_Of (I, A) loop
            Append (Result, Map_Line (I, C) & LF);
         end loop;
      else
         for Sub of Sub_Areas_Of (I, A) loop
            Append (Result, Area_Line (I, Sub) & LF);
         end loop;
      end if;
      return To_String (Result);
   end Show_Area;

   ---------------------------------------------------------------------------
   --  The JSON forms
   ---------------------------------------------------------------------------

   function Count (N : Natural) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   function Area_Members (I : Index; A : Area) return JSON.Member_Array is
     ([Member ("key", Text (A.Key)),
       Member ("name", JSON.Make_String (Area_Name (I, A))),
       Member ("folder", Text (A.Folder)),
       Member ("parent", Text (A.Parent)),
       Member ("cluster_count", Count (Natural (A.Clusters.Length))),
       Member ("file_count", Count (A.File_Count)),
       Member ("sub_areas", List_Value (A.Children)),
       Member ("words", Ordered_Value (A.Words)),
       Member ("entry_symbols", List_Value (A.Entry_Symbols)),
       Member ("uses", List_Value (A.Related))]);

   function Cluster_Members (C : Cluster) return JSON.Member_Array is
     ([Member ("key", Text (C.Key)),
       Member ("name", JSON.Make_String (Name_Of (C))),
       Member ("folder", Text (C.Folder)), Member ("area", Text (C.Area)),
       Member ("file_count", Count (Natural (C.Files.Length))),
       Member ("words", Ordered_Value (C.Words)),
       Member ("entry_symbols", List_Value (C.Entry_Symbols)),
       Member ("uses", List_Value (C.Related))]);

   function Cluster_Array (Clusters : Cluster_Vectors.Vector) return JSON.Value
   is
      Ordered : Cluster_Vectors.Vector := Clusters;
   begin
      Cluster_Sorting.Sort (Ordered);
      declare
         Items : JSON.Value_Array (1 .. Natural (Ordered.Length));
      begin
         for K in Items'Range loop
            Items (K) := JSON.Make_Object (Cluster_Members (Ordered (K)));
         end loop;
         return JSON.Make_Array (Items);
      end;
   end Cluster_Array;

   function Area_Array (I : Index; Areas : Area_Vectors.Vector)
      return JSON.Value
   is
      Ordered : Area_Vectors.Vector := Areas;
   begin
      Area_Sorting.Sort (Ordered);
      declare
         Items : JSON.Value_Array (1 .. Natural (Ordered.Length));
      begin
         for K in Items'Range loop
            Items (K) := JSON.Make_Object (Area_Members (I, Ordered (K)));
         end loop;
         return JSON.Make_Array (Items);
      end;
   end Area_Array;

   function Map_JSON (I : Index) return String is
      Ordered : Area_Vectors.Vector;
   begin
      for A of I.Areas loop
         if Length (A.Parent) = 0 then
            Ordered.Append (A);
         end if;
      end loop;
      Area_Sorting.Sort (Ordered);
      declare
         Items : JSON.Value_Array (1 .. Natural (Ordered.Length));
      begin
         for K in Items'Range loop
            Items (K) := JSON.Make_Object (Area_Members (I, Ordered (K)));
         end loop;
         return
           JSON.To_String
             (JSON.Make_Object
                ([Member ("repo", Text (I.Repo)),
                  Member ("branch", Text (I.Branch)),
                  Member ("areas", JSON.Make_Array (Items))]));
      end;
   end Map_JSON;

   function Cluster_Map_JSON (I : Index) return String is
     (JSON.To_String
        (JSON.Make_Object
           ([Member ("repo", Text (I.Repo)),
             Member ("branch", Text (I.Branch)),
             Member ("clusters", Cluster_Array (I.Clusters))])));

   function Show_Area_JSON (I : Index; A : Area) return String is
     (JSON.To_String
        (JSON.Make_Object
           (Area_Members (I, A)
            & (if A.Children.Is_Empty
               then Member ("clusters", Cluster_Array (Clusters_Of (I, A)))
               else Member ("areas", Area_Array (I, Sub_Areas_Of (I, A)))))));

   function Show_JSON (I : Index; C : Cluster) return String is
      pragma Unreferenced (I);
   begin
      return
        JSON.To_String
          (JSON.Make_Object
             (Cluster_Members (C)
              & Member ("files", List_Value (C.Files))
              & Member ("reading_set", Ordered_Value (C.Reading_Set))));
   end Show_JSON;

end Synapse.Core.Code_Index;
