with Ada.Containers.Ordered_Maps;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Byte_Source;
with Synapse.Adapters.Index_Map;
with Synapse.Adapters.Tags_Cache;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Core.Code_Index;
with Synapse.Core.Decimal_Image;
with Synapse.Core.JSON;
with Synapse.Core.Refs;
with Synapse.Core.UTF8;

package body Synapse.Commands.Refs is

   use Ada.Strings.Unbounded;
   use type Adapters.Tags_Cache.Issue;

   package Cache_Adapter renames Synapse.Adapters.Tags_Cache;
   package Support renames Synapse.Commands.Graph_Support;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   ---------------------------------------------------------------------------
   --  build-refs
   ---------------------------------------------------------------------------

   Build_Prog : constant String := "synapse-build-refs";

   Build_Usage : constant String :=
     "usage: synapse build-refs [--cache <path>] [--out <path>]" & LF & LF &
     "  --cache  the tags cache to project. Default " &
     "<work dir>/_tags_cache.bin." & LF &
     "  --out    where to write the index. Default " &
     "<work dir>/_refs.tsv." & LF;

   Rows : Unbounded_String;

   procedure Collect (Row : String) is
   begin
      Append (Rows, Row);
   end Collect;

   function Build
     (Env                  : Environment; Cache_In, Out_In : String;
      Have_Cache, Have_Out : Boolean) return Exit_Code
   is
      Cache_Path : Unbounded_String := To_Unbounded_String (Cache_In);
      Out_Path   : Unbounded_String := To_Unbounded_String (Out_In);
   begin
      --  The work directory supplies whichever default is missing, so naming
      --  both makes this usable on a cache of a repository not checked out.
      if not (Have_Cache and then Have_Out) then
         declare
            Work : constant Support.Maybe_Path :=
              Support.Work_Dir (Env, Build_Prog);
         begin
            if not Work.Found then
               return 1;
            end if;
            if not Have_Cache then
               Cache_Path := Work.Value & "/_tags_cache.bin";
            end if;
            if not Have_Out then
               Out_Path := Work.Value & "/_refs.tsv";
            end if;
         end;
      end if;

      if not Ada.Directories.Exists (To_String (Cache_Path)) then
         Complain
           (Env,
            Build_Prog & ": no tags cache at " & To_String (Cache_Path) &
            " -- run 'synapse tags-cache' first" & LF);
         return 1;
      end if;
      declare
         Cache : Cache_Adapter.Cache;
      begin
         Cache_Adapter.Open (Cache, To_String (Cache_Path));
         if Cache_Adapter.Discarded (Cache) /= Cache_Adapter.None then
            Complain
              (Env,
               Build_Prog & ": unreadable cache: " & To_String (Cache_Path) &
               LF);
            return 1;
         end if;
         --  Projected unsorted into memory: the sort needs the whole set.
         Rows := Null_Unbounded_String;
         declare
            Ignored : constant Natural :=
              Cache_Adapter.Write_Refs (Cache, Collect'Access);
            pragma Unreferenced (Ignored);
            Unsupported : constant Natural                :=
              Cache_Adapter.Unsupported_Count (Cache);
            Sorted      : constant Core.Refs.Sorted_Index :=
              Core.Refs.Sort_Unique (To_String (Rows));
         begin
            Rows := Null_Unbounded_String;
            --  Rebuilt by a rename and never appended to: the reader
            --  bisects this file, so half of one is a wrong answer.
            Adapters.Index_Map.Write_File
              (To_String (Out_Path), To_String (Sorted.Text));
            Complain
              (Env,
               Build_Prog & ": " &
               Core.Decimal_Image.Image (Sorted.Tally.Tags) & " tags (" &
               Core.Decimal_Image.Image (Sorted.Tally.Defs) & " def, " &
               Core.Decimal_Image.Image (Sorted.Tally.Refs) & " ref) over " &
               Core.Decimal_Image.Image (Sorted.Tally.Files) & " files, " &
               Core.Decimal_Image.Image (Unsupported) & " unsupported -> " &
               To_String (Out_Path) & LF);
            return 0;
         end;
      end;
   end Build;

   function Run_Build (Env : Environment; Args : Lists.Vector) return Exit_Code
   is
      Cache_Path, Out_Path : Unbounded_String;
      Have_Cache, Have_Out : Boolean  := False;
      I                    : Positive := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Cli_Args.Is_Help (Arg) then
               Complain (Env, Build_Usage);
               return 0;
            elsif Arg in "--cache" | "--out" then
               if I = Natural (Args.Length) then
                  return Usage_Error (Env, Build_Usage);
               end if;
               I := I + 1;
               if Arg = "--cache" then
                  Cache_Path := Args (I);
                  Have_Cache := True;
               else
                  Out_Path := Args (I);
                  Have_Out := True;
               end if;
            else
               return Usage_Error (Env, Build_Usage);
            end if;
         end;
         I := I + 1;
      end loop;
      return
        Build
          (Env, To_String (Cache_Path), To_String (Out_Path), Have_Cache,
           Have_Out);
   end Run_Build;

   ---------------------------------------------------------------------------
   --  callers
   ---------------------------------------------------------------------------

   Callers_Prog : constant String := "synapse-callers";

   Callers_Usage : constant String :=
     "usage: synapse callers <name> [--all | --defs] [--json [--limit <n>]]" &
     LF & "                       [--namespace <repo>@<branch>]" &
     LF & LF & "  <name>       exact symbol name (not a prefix, not a regex)" &
     LF & "  (default)    calls only, as path:line<TAB>calling expression" &
     LF & "  --all        every def and ref, as " &
     "def|ref<TAB>kind<TAB>path:line<TAB>expression" & LF &
     "  --defs       definitions only, as path:line<TAB>expression" & LF &
     "  --json       the same sites as compact JSON, each with its role, " &
     "kind," & LF &
     "               cluster and area, whether the limit left any out, and" &
     LF & "               whether the index knows any symbol at all" & LF &
     "  --limit      with --json only -- at most that many sites, 1 to " &
     "1000," & LF & "               default 200" & LF &
     "  --namespace  read another checkout's already-built index, not the " &
     "cwd's --" & LF &
     "               read-only, no checkout of it needs to exist on disk" & LF;

   Default_Limit : constant := 200;
   Max_Limit     : constant := 1_000;

   --  The decimal number Text is, 0 when it is none or is above Max.
   function Number (Text : String; Max : Positive) return Natural is
      N : Long_Long_Integer := 0;
   begin
      for C of Text loop
         if C not in '0' .. '9' then
            return 0;
         end if;
         N := N * 10 + Character'Pos (C) - Character'Pos ('0');
         if N > Long_Long_Integer (Max) then
            return 0;
         end if;
      end loop;
      return Natural (N);
   end Number;

   --  Which rows of a name are asked for.
   type Selection is (Calls, Definitions, Every_Row);

   function Selected
     (Row : Core.Refs.Row; Which : Selection) return Boolean
   is (case Which is
         when Calls       => Core.Refs.Is_Call (Row),
         when Definitions => To_String (Row.Dir) = "def",
         when Every_Row   => True);

   --  S as a JSON string. A source line need not be UTF-8: each byte that is
   --  not part of a well-formed sequence becomes U+FFFD.
   function Text_Value (S : Unbounded_String) return Core.JSON.Value is
      Raw    : constant String := To_String (S);
      Result : Unbounded_String;
      Pos    : Positive := Raw'First;
   begin
      if Core.UTF8.Is_Valid (Raw) then
         return Core.JSON.Make_String (Raw);
      end if;
      while Pos <= Raw'Last loop
         declare
            Width : constant Natural := Core.UTF8.Sequence_Length (Raw, Pos);
         begin
            if Width = 0 then
               Append (Result, Core.UTF8.Encode (16#FFFD#));
               Pos := Pos + 1;
            else
               Append (Result, Raw (Pos .. Pos + Width - 1));
               Pos := Pos + Width;
            end if;
         end;
      end loop;
      return Core.JSON.Make_String (To_String (Result));
   end Text_Value;

   --  The path of a site. Split at the last colon, as a path may begin with
   --  a drive letter.
   function Path_Of (Site : String) return String is
      Colon : constant Natural :=
        Ada.Strings.Fixed.Index (Site, ":", Ada.Strings.Backward);
   begin
      return (if Colon = 0 then Site else Site (Site'First .. Colon - 1));
   end Path_Of;

   --  The line of a site as an editor counts it, from 1; 0 when it names
   --  none. The table's own lines count from 0, as tree-sitter's do.
   function Line_Of (Site : String) return Natural is
      Colon : constant Natural :=
        Ada.Strings.Fixed.Index (Site, ":", Ada.Strings.Backward);
   begin
      return
        (if Colon = 0 then 0
         else Number (Site (Colon + 1 .. Site'Last), Natural'Last - 1) + 1);
   end Line_Of;

   --  The site as it is printed: its path and its line counted from 1.
   function Printed (Site : String) return String is
      Line : constant Natural := Line_Of (Site);
   begin
      return
        (if Line = 0 then Site
         else Path_Of (Site) & ":" & Core.Decimal_Image.Image (Line));
   end Printed;

   --  The sites of Name as compact JSON, the first Limit of Rows. Index says
   --  which cluster and area each belongs to; both are "" without one.
   --  Any_Symbol is whether the refs table has a row of any name: none means
   --  that no file is in a language with a grammar.
   function Sites_JSON
     (Name  : String; Rows : Core.Refs.Row_Vectors.Vector; Limit : Positive;
      Index : Adapters.Code_Index_Store.Maybe_Indexes.Option;
      Any_Symbol : Boolean) return String
   is
      package JSON renames Core.JSON;
      package Cluster_Maps is new Ada.Containers.Ordered_Maps
        (Unbounded_String, Natural);

      function Member (Key : String; Item : JSON.Value) return JSON.Member is
        ((Key => To_Unbounded_String (Key), Item => Item));

      Shown : constant Natural :=
        Natural'Min (Limit, Natural (Rows.Length));
      Sites : JSON.Value_Array (1 .. Shown);
      --  The position of the cluster of each path shown, 0 for none. Filled
      --  in one pass over the index, which may hold very many files.
      Places : Cluster_Maps.Map;

      function Path (K : Positive) return Unbounded_String is
        (To_Unbounded_String (Path_Of (To_String (Rows (K).Site))));
   begin
      if Index.Found then
         for K in Sites'Range loop
            Places.Include (Path (K), 0);
         end loop;
         for C in 1 .. Natural (Index.Value.Clusters.Length) loop
            for F of Index.Value.Clusters (C).Files loop
               if Places.Contains (F) then
                  Places.Replace (F, C);
               end if;
            end loop;
         end loop;
      end if;

      for K in Sites'Range loop
         declare
            Row     : Core.Refs.Row renames Rows (K);
            Place   : constant Natural :=
              (if Index.Found then Places (Path (K)) else 0);
            At_Area : Natural := 0;
            Cluster_Key, Cluster_Name, Area_Key, Area_Name : Unbounded_String;
         begin
            if Place > 0 then
               declare
                  C : Core.Code_Index.Cluster renames
                    Index.Value.Clusters (Place);
               begin
                  Cluster_Key  := C.Key;
                  Cluster_Name :=
                    (if Length (C.Name) > 0 then C.Name
                     else To_Unbounded_String
                         (Core.Code_Index.Folder_Name (To_String (C.Key))));
                  At_Area :=
                    Core.Code_Index.Area_Of (Index.Value, To_String (C.Key));
               end;
            end if;
            if At_Area > 0 then
               declare
                  A : Core.Code_Index.Area renames
                    Index.Value.Areas (At_Area);
               begin
                  Area_Key  := A.Key;
                  Area_Name :=
                    (if Length (A.Name) > 0 then A.Name
                     else To_Unbounded_String
                         (Core.Code_Index.Folder_Name
                            (To_String (A.Folder), Index.Value.Boilerplate)));
               end;
            end if;
            Sites (K) :=
              JSON.Make_Object
                ([Member ("role", Text_Value (Row.Dir)),
                  Member ("kind", Text_Value (Row.Kind)),
                  Member ("path", Text_Value (Path (K))),
                  Member
                    ("line",
                     JSON.Make_Integer
                       (Long_Long_Integer (Line_Of (To_String (Row.Site))))),
                  Member ("text", Text_Value (Row.Expr)),
                  Member ("cluster", Text_Value (Cluster_Key)),
                  Member ("cluster_name", Text_Value (Cluster_Name)),
                  Member ("area", Text_Value (Area_Key)),
                  Member ("area_name", Text_Value (Area_Name))]);
         end;
      end loop;
      return
        JSON.To_String
          (JSON.Make_Object
             ([Member ("name", Text_Value (To_Unbounded_String (Name))),
               Member ("rows", JSON.Make_Array (Sites)),
               Member
                 ("more",
                  JSON.Make_Boolean (Natural (Rows.Length) > Shown)),
               Member ("symbols", JSON.Make_Boolean (Any_Symbol))]));
   end Sites_JSON;

   function Callers_Usage_Error (Env : Environment) return Exit_Code is
   begin
      Complain (Env, Callers_Usage);
      Cli_Args.Print_Map_For (Env, "callers");
      return 2;
   end Callers_Usage_Error;

   function Callers
     (Env     : Environment; Name : String; Which : Selection;
      As_JSON : Boolean; Limit : Positive; Refs_In : String;
      Have_Refs : Boolean; Namespace : String; Have_Namespace : Boolean)
      return Exit_Code
   is
      Refs_Path : Unbounded_String := To_Unbounded_String (Refs_In);
      --  The work directory, "" with --refs: a table named by its file has
      --  no code index beside it.
      Work_Path : Unbounded_String;
   begin
      if not Have_Refs then
         declare
            Work : constant Support.Maybe_Path :=
              (if Have_Namespace then
                 Support.Work_Dir_For_Namespace (Env, Namespace, Callers_Prog)
               else Support.Work_Dir (Env, Callers_Prog));
         begin
            if not Work.Found then
               return 1;
            end if;
            Work_Path := Work.Value;
            Refs_Path := Work.Value & "/_refs.tsv";
         end;
      end if;

      --  Not 0: a missing index is "could not run", distinct from no rows of
      --  one that was built, which is "checked, not called".
      declare
         Index : Adapters.File_Byte_Source.Source;
      begin
         begin
            Adapters.File_Byte_Source.Open (Index, To_String (Refs_Path));
         exception
            when others =>
               Complain
                 (Env,
                  Callers_Prog & ": no reference index at " &
                  To_String (Refs_Path) & " -- run `synapse build-refs`" & LF);
               return 1;
         end;
         declare
            Found    : constant Core.Refs.Row_Vectors.Vector :=
              Core.Refs.Find (Index, Name);
            Wanted   : Core.Refs.Row_Vectors.Vector;
            Out_Text : Unbounded_String;
         begin
            for Row of Found loop
               if Selected (Row, Which) then
                  Wanted.Append (Row);
               end if;
            end loop;
            if As_JSON then
               Say
                 (Env,
                  Sites_JSON
                    (Name, Wanted, Limit,
                     (if Have_Refs then
                        Adapters.Code_Index_Store.Maybe_Indexes.None
                      else Adapters.Code_Index_Store.Read
                          (To_String (Work_Path)).Index),
                     Any_Symbol => Index.Size > 0) & LF);
               return 0;
            end if;
            for Row of Wanted loop
               if Which = Every_Row then
                  Append
                    (Out_Text,
                     Row.Dir & HT & Row.Kind & HT &
                     Printed (To_String (Row.Site)) & HT & Row.Expr & LF);
               else
                  Append
                    (Out_Text,
                     Printed (To_String (Row.Site)) & HT & Row.Expr & LF);
               end if;
            end loop;
            Say (Env, To_String (Out_Text));
            return 0;   --  whenever the index was readable, however few rows
         end;
      end;
   end Callers;

   function Run_Callers
     (Env : Environment; Args : Lists.Vector) return Exit_Code
   is
      Name, Refs_Path, Namespace          : Unbounded_String;
      All_Rows, Have_Refs, Have_Namespace : Boolean  := False;
      Defs_Only, As_JSON, Have_Limit      : Boolean  := False;
      Limit                               : Natural  := Default_Limit;
      I                                   : Positive := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Cli_Args.Is_Help (Arg) then
               Complain (Env, Callers_Usage);
               return 0;
            elsif Arg = "--all" then
               All_Rows := True;
            elsif Arg = "--defs" then
               Defs_Only := True;
            elsif Arg = "--json" then
               As_JSON := True;
            elsif Arg = "--limit" then
               if I = Natural (Args.Length) then
                  return Callers_Usage_Error (Env);
               end if;
               I          := I + 1;
               Limit      := Number (To_String (Args (I)), Max_Limit);
               Have_Limit := True;
               if Limit = 0 then
                  return Callers_Usage_Error (Env);
               end if;
            elsif Arg in "--refs" | "--namespace" then
               if I = Natural (Args.Length) then
                  return Callers_Usage_Error (Env);
               end if;
               I := I + 1;
               if Arg = "--refs" then
                  Refs_Path := Args (I);
                  Have_Refs := True;
               else
                  Namespace      := Args (I);
                  Have_Namespace := True;
               end if;
            elsif Arg'Length > 0 and then Arg (Arg'First) = '-' then
               return Callers_Usage_Error (Env);
            elsif Length (Name) = 0 then
               Name := Args (I);
            else
               return Callers_Usage_Error (Env);
            end if;
         end;
         I := I + 1;
      end loop;
      if Length (Name) = 0
        or else (All_Rows and then Defs_Only)
        or else (Have_Limit and then not As_JSON)
      then
         return Callers_Usage_Error (Env);
      end if;
      if Have_Refs and then Have_Namespace then
         Complain
           (Env,
            Callers_Prog & ": --refs already names the index directly -- " &
            "--namespace has nothing to do" & LF);
         return 2;
      end if;
      return
        Callers
          (Env, To_String (Name),
           (if All_Rows then Every_Row
            elsif Defs_Only then Definitions
            else Calls),
           As_JSON, Limit, To_String (Refs_Path), Have_Refs,
           To_String (Namespace), Have_Namespace);
   end Run_Callers;

end Synapse.Commands.Refs;
