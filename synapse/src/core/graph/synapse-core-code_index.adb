with Ada.Characters.Handling;
with Ada.Containers;
with Ada.Characters.Latin_1;
with Ada.Exceptions;
with Ada.Strings.Fixed;

with Synapse.Core.Clustering;
with Synapse.Core.JSON;

package body Synapse.Core.Code_Index is

   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   package Text_Sorting is new Text_Lists.Vectors.Generic_Sorting;

   function Key_Before (L, R : Cluster) return Boolean is (L.Key < R.Key);

   package Cluster_Sorting is new Cluster_Vectors.Generic_Sorting (Key_Before);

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
          Member ("reading_set", List_Value (C.Reading_Set))]));

   function To_JSON (I : Index) return String is
      Ordered : Cluster_Vectors.Vector := I.Clusters;
   begin
      Cluster_Sorting.Sort (Ordered);
      declare
         Items : JSON.Value_Array (1 .. Natural (Ordered.Length));
      begin
         for K in Items'Range loop
            Items (K) := Cluster_Value (Ordered (K));
         end loop;
         return
           JSON.To_String
             (JSON.Make_Object
                ([Member ("version", JSON.Make_Integer (1)),
                  Member ("repo", Text (I.Repo)),
                  Member ("branch", Text (I.Branch)),
                  Member ("remote", Text (I.Remote)),
                  Member ("head", Text (I.Head)),
                  Member ("boilerplate", Ordered_Value (I.Boilerplate)),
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
         Reading_Set   => List_Member (V, Prefix, "reading_set"));
   end Read_Cluster;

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
           or else JSON.As_Integer (Version) /= 1
         then
            Refuse ("version", "expected 1");
         end if;
      end;
      Result.Repo := String_Member (Document, "", "repo");
      Result.Branch := String_Member (Document, "", "branch");
      Result.Remote := String_Member (Document, "", "remote");
      Result.Head := String_Member (Document, "", "head");
      Result.Boilerplate := List_Member (Document, "", "boilerplate");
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

end Synapse.Core.Code_Index;
