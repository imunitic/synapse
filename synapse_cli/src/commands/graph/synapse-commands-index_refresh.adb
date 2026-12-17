with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.File_Byte_Source;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.Tags_Cache;
with Synapse.Commands.Context;
with Synapse.Commands.Declared;
with Synapse.Commands.Enumerate;
with Synapse.Commands.Graph_Support;
with Synapse.Commands.Rank;
with Synapse.Commands.Tagging_Support;
with Synapse.Commands.Tags_Cache;
with Synapse.Commands.Vocab;
with Synapse.Core.Areas;
with Synapse.Core.Clustering;
with Synapse.Core.Code_Index;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Enumerate;
with Synapse.Core.Gate;
with Synapse.Core.Grammar_Registry;
with Synapse.Core.Hashing;
with Synapse.Core.Identity;
with Synapse.Core.Links;
with Synapse.Core.Rank;
with Synapse.Core.Refs;
with Synapse.Core.Text_Buffers;
with Synapse.Core.Timestamps;
with Synapse.Ports.Process_Runner;

package body Synapse.Commands.Index_Refresh is

   use Ada.Strings.Unbounded;
   use type Tagging_Support.Load_Status;

   package Support renames Synapse.Commands.Graph_Support;
   package Store renames Synapse.Adapters.Code_Index_Store;
   package Cache_Adapter renames Synapse.Adapters.Tags_Cache;
   package Clustering renames Synapse.Core.Clustering;
   package Code_Index renames Synapse.Core.Code_Index;
   package Links renames Synapse.Core.Links;
   package Runner renames Synapse.Ports.Process_Runner;

   Prog : constant String    := "index refresh";
   LF   : constant Character := Character'Val (10);
   HT   : constant Character := Character'Val (9);

   --  What a test file is keyed under while the groups it may reference are
   --  counted: no group key starts with a NUL, so the two cannot meet.
   Test_Mark : constant Character := ASCII.NUL;

   --  The output of `git Args` in Root, its trailing line feeds dropped, or
   --  "" when git failed.
   function Git
     (Env : Environment; Root : String; A1, A2, A3 : String := "")
      return String
   is
      Args : Lists.Vector;
   begin
      if A1 /= "" then
         Args.Append (To_Unbounded_String (A1));
      end if;
      if A2 /= "" then
         Args.Append (To_Unbounded_String (A2));
      end if;
      if A3 /= "" then
         Args.Append (To_Unbounded_String (A3));
      end if;
      declare
         R : constant Runner.Result :=
           Env.Runner.Run
             ("git", Args, (Cwd => To_Unbounded_String (Root), others => <>));
      begin
         if not Runner.Succeeded (R) then
            return "";
         end if;
         return
           Ada.Strings.Fixed.Trim
             (To_String (R.Output),
              Ada.Strings.Maps.To_Set (" " & LF & ASCII.CR),
              Ada.Strings.Maps.To_Set (" " & LF & ASCII.CR));
      end;
   exception
      when Runner.Process_Failure =>
         return "";
   end Git;

   --  The part of a namespace name before its `@`.
   function Repo_Part (Namespace : String) return String is
      At_Sign : constant Natural := Ada.Strings.Fixed.Index (Namespace, "@");
   begin
      return
        (if At_Sign = 0 then Namespace
         else Namespace (Namespace'First .. At_Sign - 1));
   end Repo_Part;

   --  The lines of a text, empty ones and a trailing CR left out.
   function Lines_Of (Text : String) return Lists.Vector is
      Result : Lists.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = LF then
            declare
               Last : Natural := I - 1;
            begin
               if Last >= Start and then Text (Last) = ASCII.CR then
                  Last := Last - 1;
               end if;
               if Last >= Start then
                  Result.Append (To_Unbounded_String (Text (Start .. Last)));
               end if;
               Start := I + 1;
            end;
         end if;
      end loop;
      return Result;
   end Lines_Of;

   --  A namespace with no index yet starts from the nearest sibling's: among
   --  the other `{repo}@*` folders of the work directory root whose index
   --  has this remote, the one whose recorded head is the fewest commits
   --  behind this `HEAD` from their merge base, ties by name. Its tags cache
   --  is copied in, so the first refresh tags only what differs, and the
   --  refresh says which sibling it started from.
   procedure Seed (Env : Environment; Root, Work, Remote : String) is
      Parent : constant String := Ada.Directories.Containing_Directory (Work);
      Own    : constant String := Ada.Directories.Simple_Name (Work);
      Prefix : constant String := Repo_Part (Own) & "@";
      Names  : Lists.Set;
      Best   : Unbounded_String;
      Fewest : Natural         := Natural'Last;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      begin
         Ada.Directories.Start_Search
           (Search, Parent, "",
            [Ada.Directories.Directory => True, others => False]);
      exception
         when others =>
            return;
      end;
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Ada.Directories.Simple_Name (Item);
         begin
            if Name /= Own and then Name'Length > Prefix'Length
              and then Name (Name'First .. Name'First + Prefix'Length - 1) =
                Prefix
            then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Ada.Directories.End_Search (Search);

      for Name of Names loop   --  in name order, so a tie keeps the first
         declare
            Sibling : constant String            := Parent & "/" & Name;
            Read    : constant Store.Read_Outcome := Store.Read (Sibling);
         begin
            if Read.Index.Found
              and then To_String (Read.Index.Value.Remote) = Remote
              and then Length (Read.Index.Value.Head) > 0
            then
               declare
                  Base : constant String :=
                    Git
                      (Env, Root, "merge-base", "HEAD",
                       To_String (Read.Index.Value.Head));
               begin
                  if Base /= "" then
                     declare
                        Count : constant String :=
                          Git (Env, Root, "rev-list", "--count",
                               Base & "..HEAD");
                     begin
                        if Count /= ""
                          and then (for all C of Count => C in '0' .. '9')
                          and then Natural'Value (Count) < Fewest
                        then
                           Fewest := Natural'Value (Count);
                           Best   := To_Unbounded_String (Sibling);
                        end if;
                     end;
                  end if;
               end;
            end if;
         end;
      end loop;

      if Length (Best) > 0
        and then Ada.Directories.Exists (To_String (Best) & "/_tags_cache.bin")
      then
         begin
            Ada.Directories.Copy_File
              (To_String (Best) & "/_tags_cache.bin",
               Work & "/_tags_cache.bin");
            Say
              (Env,
               Prog & ": seeded from " &
               Ada.Directories.Simple_Name (To_String (Best)) & LF);
         exception
            when others =>
               Complain
                 (Env,
                  Prog & ": could not seed from " & To_String (Best) & LF);
         end;
      end if;
   end Seed;

   Rows : Core.Text_Buffers.Buffer;

   procedure Collect (Row : String) is
   begin
      Core.Text_Buffers.Append (Rows, Row);
   end Collect;

   --  Removes from Cache every path not in Present: a file that was deleted
   --  or moved would otherwise stay in `_refs.tsv`.
   procedure Drop_Gone
     (Env     :        Environment; Cache : in out Cache_Adapter.Cache;
      Present :        Lists.Sets.Set)
   is
      Gone    : Lists.Vector;
      Path    : Unbounded_String;
      Item    : Cache_Adapter.Value;
      Ignored : Natural;
   begin
      for I in 1 .. Cache_Adapter.Count (Cache) loop
         Cache_Adapter.Entry_At (Cache, I, Path, Item);
         if not Present.Contains (To_String (Path)) then
            Gone.Append (Path);
         end if;
      end loop;
      if not Gone.Is_Empty then
         Ignored :=
           Cache_Adapter.Commit
             (Cache, Cache_Adapter.Update_Vectors.Empty_Vector, Gone);
      end if;
   exception
      when others =>
         Complain (Env, Prog & ": tags cache write failed (non-fatal)" & LF);
   end Drop_Gone;

   --  `_refs.tsv` rebuilt from the cache, as `build-refs` builds it. The rows
   --  are held once: sorted by their positions and written out in pieces,
   --  so a table of a gigabyte is not copied whole along the way. Defined
   --  gets the name of every definition among them.
   procedure Write_Refs
     (Cache   : in out Cache_Adapter.Cache; Refs_Path : String;
      Defined : in out Vocab.Name_Sets.Set)
   is
      Ignored : Natural;
      --  The rows of one name are adjacent, so this one is in Defined already.
      Last    : Unbounded_String;

      procedure Note_Definition (Line : String) is
         Tab : constant Natural := Ada.Strings.Fixed.Index (Line, [1 => HT]);
      begin
         if Tab > Line'First
           and then Ada.Strings.Fixed.Head
             (Line (Tab + 1 .. Line'Last), 4) = "def" & HT
           and then Line (Line'First .. Tab - 1) /= Last
         then
            Last := To_Unbounded_String (Line (Line'First .. Tab - 1));
            Defined.Include (Line (Line'First .. Tab - 1));
         end if;
      end Note_Definition;

      procedure Write_Sorted (Unsorted : String) is
         procedure Produce
           (Put : not null access procedure (Bytes : String))
         is
            procedure Emit (Line : String) is
            begin
               Put (Line);
               Put ([1 => LF]);
               Note_Definition (Line);
            end Emit;

            procedure Each is new Core.Refs.For_Each_Unique_Line (Emit);
         begin
            Each (Unsorted);
         end Produce;
      begin
         Adapters.Atomic_File.Write_Pieces (Refs_Path, Produce'Access);
      end Write_Sorted;
   begin
      Core.Text_Buffers.Clear (Rows);
      Ignored := Cache_Adapter.Write_Refs (Cache, Collect'Access);
      Core.Text_Buffers.Read (Rows, Write_Sorted'Access);
      Core.Text_Buffers.Clear (Rows);
   exception
      when others =>
         Core.Text_Buffers.Clear (Rows);
         raise;
   end Write_Refs;

   --  The edges between the nodes Map puts each path in, uncapped, over the
   --  refs index at Refs_Path. None when the index cannot be read.
   function Edges_Over
     (Refs_Path : String; Map : Clustering.Path_To_Key.Map)
      return Links.Edge_Vectors.Vector
   is
      Nodes  : Links.Path_Nodes.Map;
      Named  : Lists.Set;
      Source : Adapters.File_Byte_Source.Source;
   begin
      for C in Map.Iterate loop
         Nodes.Insert
           (Clustering.Path_To_Key.Key (C),
            Lists.Vectors.To_Vector
              (To_Unbounded_String (Clustering.Path_To_Key.Element (C)), 1));
         Named.Include (Clustering.Path_To_Key.Element (C));
      end loop;
      Adapters.File_Byte_Source.Open (Source, Refs_Path);
      return
        Links.Compute
          (Source, Nodes, Natural (Named.Length),
           (Top => 0, Symbols_Shown => 0));
   exception
      when others =>
         return Links.Edge_Vectors.Empty_Vector;
   end Edges_Over;

   --  `Clustering.Outside_References` over Refs, the opened refs index. None
   --  when it cannot be read.
   function Outside_Uses
     (Refs    : in out Adapters.File_Byte_Source.Source;
      Key     :        String;
      Symbols :        Lists.Vector;
      Owner   :        Clustering.Path_To_Key.Map)
      return Clustering.Path_Counts.Map
   is
   begin
      return Clustering.Outside_References (Refs, Key, Symbols, Owner);
   exception
      when others =>
         return Clustering.Path_Counts.Empty_Map;
   end Outside_Uses;

   function Map_Of
     (Groups : Clustering.Group_Vectors.Vector)
      return Clustering.Path_To_Key.Map
   is
      Result : Clustering.Path_To_Key.Map;
   begin
      for G of Groups loop
         for F of G.Files loop
            Result.Include (To_String (F), To_String (G.Key));
         end loop;
      end loop;
      return Result;
   end Map_Of;

   --  The stems of each flat group as nodes, so the edges between them weigh
   --  how the group may be split: by group key, from one pass over the refs
   --  index at Refs_Path, however many groups are flat. A flat group has an
   --  entry even with no edges; none has one when the index cannot be read.
   function Stem_Edges
     (Refs_Path : String; Groups : Clustering.Group_Vectors.Vector)
      return Links.Partition_Edges.Map
   is
      Partitions : Links.Partition_Maps.Map;
      Source     : Adapters.File_Byte_Source.Source;
   begin
      for G of Groups loop
         if G.Flat then
            declare
               Nodes : Links.Path_Nodes.Map;
            begin
               for F of G.Files loop
                  Nodes.Include
                    (To_String (F),
                     Lists.Vectors.To_Vector
                       (To_Unbounded_String
                          (Clustering.Stem_Of (To_String (F))),
                        1));
               end loop;
               Partitions.Include (To_String (G.Key), Nodes);
            end;
         end if;
      end loop;
      if Partitions.Is_Empty then
         return Links.Partition_Edges.Empty_Map;
      end if;
      Adapters.File_Byte_Source.Open (Source, Refs_Path);
      return
        Links.Compute_Partitioned
          (Source, Partitions, (Top => 0, Symbols_Shown => 0));
   exception
      when others =>
         return Links.Partition_Edges.Empty_Map;
   end Stem_Edges;

   --  The group each test references most: the first edge out of it, since
   --  Compute orders a node's edges heaviest first, ties by key.
   function Refs_Targets
     (Refs_Path : String; Groups : Clustering.Group_Vectors.Vector;
      Tests     : Lists.Vector) return Clustering.Path_To_Key.Map
   is
      Map    : Clustering.Path_To_Key.Map := Map_Of (Groups);
      Result : Clustering.Path_To_Key.Map;
   begin
      for T of Tests loop
         Map.Include (To_String (T), Test_Mark & To_String (T));
      end loop;
      for E of Edges_Over (Refs_Path, Map) loop
         declare
            From : constant String := To_String (E.From);
            To   : constant String := To_String (E.To);
         begin
            if From'Length > 1 and then From (From'First) = Test_Mark
              and then (To'Length = 0 or else To (To'First) /= Test_Mark)
              and then not Result.Contains (From (From'First + 1 .. From'Last))
            then
               Result.Insert (From (From'First + 1 .. From'Last), To);
            end if;
         end;
      end loop;
      return Result;
   end Refs_Targets;

   --  The deepest folder holding every file, "" when that is the root.
   --  Files with the tests left out: a test is not the first thing to read.
   function Without_Tests (Files : Lists.Vector) return Lists.Vector is
      Result : Lists.Vector;
   begin
      for F of Files loop
         if not Core.Rank.Is_Test (To_String (F)) then
            Result.Append (F);
         end if;
      end loop;
      return Result;
   end Without_Tests;

   function Common_Folder (Files : Lists.Vector) return String is
      Common : Unbounded_String;
      First  : Boolean := True;

      function Folder_Of (Path : String) return String is
         Slash : constant Natural :=
           Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
      begin
         return (if Slash = 0 then "" else Path (Path'First .. Slash - 1));
      end Folder_Of;

      --  Whether Folder is Inner or holds it.
      function Holds (Folder, Inner : String) return Boolean is
        (Folder = Inner
         or else (Inner'Length > Folder'Length
                  and then Inner
                    (Inner'First .. Inner'First + Folder'Length - 1) = Folder
                  and then Inner (Inner'First + Folder'Length) = '/'));
   begin
      for F of Files loop
         declare
            Folder : constant String := Folder_Of (To_String (F));
         begin
            if First then
               Common := To_Unbounded_String (Folder);
               First  := False;
            else
               while Length (Common) > 0
                 and then not Holds (To_String (Common), Folder)
               loop
                  Common :=
                    To_Unbounded_String (Folder_Of (To_String (Common)));
               end loop;
            end if;
         end;
      end loop;
      return To_String (Common);
   end Common_Folder;

   --  The namespace every file of Files that declares one declares, when
   --  they all declare the same and none is without; else "".
   function Common_Namespace
     (Files : Lists.Vector; Declared : Links.Path_Sets.Map) return String
   is
      Common : Unbounded_String;
      Seen   : Boolean := False;
   begin
      for F of Files loop
         declare
            Path : constant String := To_String (F);
         begin
            if not Core.Rank.Is_Test (Path) then
               if not Declared.Contains (Path)
                 or else Declared.Element (Path).Is_Empty
               then
                  return "";
               end if;
               declare
                  Ns : constant String :=
                    Declared.Element (Path).First_Element;
               begin
                  if not Seen then
                     Common := To_Unbounded_String (Ns);
                     Seen   := True;
                  elsif To_String (Common) /= Ns then
                     return "";
                  end if;
               end;
            end if;
         end;
      end loop;
      return To_String (Common);
   end Common_Namespace;

   package Positions is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Positive,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   package Word_Counts is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Long_Long_Integer,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   package Cluster_Words is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Word_Counts.Map,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Word_Counts."=");

   --  The `group<TAB>word<TAB>count` table as counts per group.
   function Counts_Of (Table : String) return Cluster_Words.Map is
      Result : Cluster_Words.Map;
      Start  : Positive := Table'First;
   begin
      for I in Table'First .. Table'Last + 1 loop
         if I > Table'Last or else Table (I) = LF then
            declare
               Line  : constant String  := Table (Start .. I - 1);
               Tab_1 : constant Natural :=
                 Ada.Strings.Fixed.Index (Line, "" & HT);
               Tab_2 : constant Natural :=
                 (if Tab_1 = 0 then 0
                  else Ada.Strings.Fixed.Index (Line, "" & HT, Tab_1 + 1));
            begin
               if Tab_2 > 0 then
                  declare
                     Group : constant String := Line (Line'First .. Tab_1 - 1);
                     Word  : constant String := Line (Tab_1 + 1 .. Tab_2 - 1);
                     Tab_3 : constant Natural :=
                       Ada.Strings.Fixed.Index (Line, "" & HT, Tab_2 + 1);
                     Count : constant Long_Long_Integer :=
                       Long_Long_Integer'Value
                         (Line (Tab_2 + 1 ..
                                  (if Tab_3 = 0 then Line'Last
                                   else Tab_3 - 1)));
                  begin
                     if not Result.Contains (Group) then
                        Result.Insert (Group, Word_Counts.Empty_Map);
                     end if;
                     declare
                        Counts : Word_Counts.Map renames
                          Result.Reference (Group);
                     begin
                        if Counts.Contains (Word) then
                           Counts.Replace (Word, Counts (Word) + Count);
                        else
                           Counts.Insert (Word, Count);
                        end if;
                     end;
                  exception
                     when Constraint_Error =>
                        null;
                  end;
               end if;
            end;
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Counts_Of;

   --  The areas of Index at every level, cut from its clusters' folders, and
   --  on each cluster the key of the deepest area holding it. An area is
   --  named by its folder, or by its cluster when each cluster is an area.
   --  Its words are summed from its clusters' and scored among its
   --  siblings; its entry symbols and uses come from the edges between the
   --  areas of its level, every level from one pass over the refs index at
   --  Refs_Path.
   procedure Add_Areas
     (Vocab_Table :        String;
      Refs_Path :        String;
      Chains    :        Lists.Vector;
      Index     : in out Code_Index.Index)
   is
      Placed    : Core.Areas.Placed_Vectors.Vector;
      Position  : Positions.Map;
      Area_At   : Positions.Map;
      Depth     : Positions.Map;
      Max_Depth : Natural := 0;
   begin
      for I in Index.Clusters.First_Index .. Index.Clusters.Last_Index loop
         declare
            Key  : constant String := To_String (Index.Clusters (I).Key);
            Hash : constant Natural := Ada.Strings.Fixed.Index (Key, "#");
         begin
            --  A cluster sits at the folder of its key, its own source
            --  folder: the folder all its files share is the root for
            --  most clusters once tests from another tree are attached.
            Placed.Append
              (Core.Areas.Placed_Cluster'
                 (Key    => Index.Clusters (I).Key,
                  Folder =>
                    To_Unbounded_String
                      (if Hash = 0 then Key
                       else Key (Key'First .. Hash - 1))));
         end;
         Position.Include (To_String (Index.Clusters (I).Key), I);
      end loop;

      --  The areas, their names, counts and parents; Tree gives them in key
      --  order, a parent before or after its sub-areas.
      for G of Core.Areas.Tree (Placed) loop
         declare
            A   : Code_Index.Area;
            Key : constant String := To_String (G.Key);
         begin
            A.Key      := G.Key;
            A.Folder   := G.Folder;
            A.Parent   := G.Parent;
            A.Clusters := G.Clusters;
            for K of G.Clusters loop
               A.File_Count :=
                 A.File_Count
                 + Natural
                     (Index.Clusters (Position.Element (To_String (K)))
                        .Files.Length);
            end loop;
            if Natural (G.Clusters.Length) = 1
              and then G.Clusters.First_Element = G.Key
            then
               A.Name :=
                 Index.Clusters (Position.Element (Key)).Name;
            else
               A.Name :=
                 To_Unbounded_String
                   (Code_Index.Folder_Name (To_String (G.Folder), Chains)
                    & (if Ada.Strings.Fixed.Index (Key, "#(other)") > 0
                       and then Key'Length >= 8
                       and then Key (Key'Last - 7 .. Key'Last) = "#(other)"
                       then " (other)"
                       elsif Key'Length >= 6
                       and then Key (Key'Last - 5 .. Key'Last) = "#(own)"
                       then " (own)"
                       else ""));
            end if;
            Index.Areas.Append (A);
            Area_At.Include (Key, Natural (Index.Areas.Length));
         end;
      end loop;

      --  Children and depths.
      for K in Index.Areas.First_Index .. Index.Areas.Last_Index loop
         declare
            Parent : constant String := To_String (Index.Areas (K).Parent);
         begin
            if Parent /= "" then
               Index.Areas (Area_At.Element (Parent)).Children.Append
                 (Index.Areas (K).Key);
            end if;
         end;
      end loop;
      for K in Index.Areas.First_Index .. Index.Areas.Last_Index loop
         declare
            D : Natural := 1;
            P : Unbounded_String := Index.Areas (K).Parent;
         begin
            while Length (P) > 0 loop
               D := D + 1;
               P := Index.Areas (Area_At.Element (To_String (P))).Parent;
            end loop;
            Depth.Include (To_String (Index.Areas (K).Key), D);
            Max_Depth := Natural'Max (Max_Depth, D);
            if Index.Areas (K).Children.Is_Empty then
               for C of Index.Areas (K).Clusters loop
                  Index.Clusters (Position.Element (To_String (C))).Area :=
                    Index.Areas (K).Key;
               end loop;
            end if;
         end;
      end loop;

      --  Words: each cluster's counts once, summed per area and scored
      --  among the area's siblings.
      begin
         declare
            Per_Cluster : constant Cluster_Words.Map :=
              Counts_Of (Vocab_Table);
            Parents     : Lists.Set;
         begin
            for A of Index.Areas loop
               Parents.Include (To_String (A.Parent));
            end loop;
            for Parent of Parents loop
               declare
                  Table : Core.Text_Buffers.Buffer;

                  procedure Score (Text : String) is
                  begin
                     for W of Core.Gate.Distinctive_Words (Text) loop
                        Index.Areas (Area_At.Element (To_String (W.Group)))
                          .Words := W.Words;
                     end loop;
                  end Score;
               begin
                  for A of Index.Areas loop
                     if A.Parent = Parent then
                        declare
                           Sum : Word_Counts.Map;
                        begin
                           for C of A.Clusters loop
                              if Per_Cluster.Contains (To_String (C)) then
                                 for P in Per_Cluster.Constant_Reference
                                            (To_String (C)).Iterate
                                 loop
                                    declare
                                       Word : constant String :=
                                         Word_Counts.Key (P);
                                       N    : constant Long_Long_Integer :=
                                         Word_Counts.Element (P);
                                    begin
                                       if Sum.Contains (Word) then
                                          Sum.Replace (Word, Sum (Word) + N);
                                       else
                                          Sum.Insert (Word, N);
                                       end if;
                                    end;
                                 end loop;
                              end if;
                           end loop;
                           for P in Sum.Iterate loop
                              Core.Text_Buffers.Append
                                (Table,
                                 To_String (A.Key) & HT & Word_Counts.Key (P)
                                 & HT
                                 & Core.Decimal_Image.Image
                                     (Natural'Min
                                        (Natural (Long_Long_Integer'Min
                                           (Word_Counts.Element (P),
                                            Long_Long_Integer
                                              (Natural'Last))),
                                         Natural'Last))
                                 & LF);
                           end loop;
                        end;
                     end if;
                  end loop;
                  Core.Text_Buffers.Read (Table, Score'Access);
               end;
            end loop;
         end;
      end;

      --  Entry symbols and uses: the edges between the areas of each
      --  level, a file at a level below its deepest area counted for that
      --  area, every level from one pass.
      declare
         Layers : Links.Partition_Maps.Map;
      begin
         for D in 1 .. Max_Depth loop
            declare
               Nodes : Links.Path_Nodes.Map;
            begin
               for C of Index.Clusters loop
                  declare
                     --  Its areas from the top down, from its deepest area
                     --  up the parents.
                     Chain : Code_Index.Position_Lists.Vector;
                     At_K  : Unbounded_String := C.Area;
                  begin
                     while Length (At_K) > 0 loop
                        Chain.Prepend (Area_At.Element (To_String (At_K)));
                        At_K :=
                          Index.Areas (Area_At.Element (To_String (At_K)))
                            .Parent;
                     end loop;
                     if not Chain.Is_Empty then
                        declare
                           At_D : constant Positive :=
                             Chain (Natural'Min (D, Natural (Chain.Length)));
                           Node : constant Unbounded_String :=
                             Index.Areas (At_D).Key;
                        begin
                           for F of C.Files loop
                              Nodes.Include
                                (To_String (F),
                                 Lists.Vectors.To_Vector (Node, 1));
                           end loop;
                        end;
                     end if;
                  end;
               end loop;
               Layers.Include (Core.Decimal_Image.Image (D), Nodes);
            end;
         end loop;
         declare
            Source : Adapters.File_Byte_Source.Source;
            Edges  : Links.Partition_Edges.Map;
         begin
            begin
               Adapters.File_Byte_Source.Open (Source, Refs_Path);
               Edges :=
                 Links.Compute_Layered
                   (Source, Layers, (Top => 0, Symbols_Shown => 0));
            exception
               when others =>
                  Edges.Clear;
            end;
            for A of Index.Areas loop
               declare
                  Level : constant String :=
                    Core.Decimal_Image.Image
                      (Depth.Element (To_String (A.Key)));
               begin
                  if Edges.Contains (Level) then
                     A.Entry_Symbols :=
                       Clustering.Entry_Symbols
                         (To_String (A.Key), Edges.Element (Level));
                     A.Related :=
                       Clustering.Related
                         (To_String (A.Key), Edges.Element (Level));
                  end if;
               end;
            end loop;
         end;
      end;
   end Add_Areas;

   function Refresh
     (Env : Environment; Repo : String := ".")
      return Exit_Code
   is
      Chains : constant Lists.Vector := Context.Module_Chains (Env);
      Resolved : Core.Identity.Resolved;
   begin
      begin
         Resolved := Adapters.Git_Identity.Resolve (Repo);
      exception
         when Core.Identity.Detached_Head =>
            Complain (Env, Core.Identity.Detached_Message & LF);
            return 1;
         when others =>
            Complain (Env, Prog & ": not inside a git repo" & LF);
            return 1;
      end;
      declare
         Found : constant Support.Maybe_Path :=
           Support.Work_Dir (Env, Prog, Repo);
      begin
         if not Found.Found then
            return 1;
         end if;
         declare
            Work      : constant String := To_String (Found.Value);
            Root      : constant String :=
              To_String (Resolved.Where.Repo_Root);
            Refs_Path : constant String := Work & "/_refs.tsv";
            Lock      : Adapters.Dir_Lock.Lock;
         begin
            Ada.Directories.Create_Path (Work);
            Adapters.Dir_Lock.Try_Acquire
              (Store.Refresh_Lock (Work), Store.Lock_Stale_After, Lock);
            if not Adapters.Dir_Lock.Held (Lock) then
               Complain (Env, Prog & ": another refresh is running" & LF);
               return 0;
            end if;

            declare
               Head   : constant String :=
                 Git (Env, Root, "rev-parse", "HEAD");
               Remote : constant String := To_String (Resolved.Remote);
            begin
               if not Ada.Directories.Exists (Store.Path (Work)) then
                  Seed (Env, Root, Work, Remote);
               end if;
               if not Enumerate.Ensure (Env, Root, Work, Reenumerate => True)
               then
                  return 1;
               end if;
               --  A first build of a large repository outlasts the window:
               --  the lock is renewed after each phase.
               Adapters.Dir_Lock.Renew (Lock);

               declare
                  Listing  : Unbounded_String;
                  Read     : Boolean;
                  Registry : Core.Grammar_Registry.Registry;
                  Reg_Path : Unbounded_String;
                  Status   : Tagging_Support.Load_Status;
               begin
                  Support.Read_File
                    (Work & "/all.txt", 256 * 1_024 * 1_024, Listing, Read);
                  if not Read then
                     Complain (Env, Prog & ": cannot read all.txt" & LF);
                     return 1;
                  end if;
                  Tagging_Support.Load_Registry
                    (Env, Registry, Reg_Path, Status);
                  if Status /= Tagging_Support.Loaded then
                     Complain
                       (Env, Prog & ": cannot read the grammar registry" & LF);
                     return 1;
                  end if;

                  declare
                     All_Files : constant Lists.Vector :=
                       Lines_Of (To_String (Listing));
                     Usable    : constant Lists.Vector :=
                       Core.Grammar_Registry.Usable_Extensions (Registry);
                     Cache     : Cache_Adapter.Cache;
                     Requested : Cache_Adapter.Path_Hash_Vectors.Vector;
                     Tests     : Lists.Vector;
                     Sources    : Lists.Vector;
                     Defined   : Vocab.Name_Sets.Set;
                     --  The listed files, without those that cannot be read.
                     Present   : Lists.Sets.Set;
                  begin
                     --  Tag what the cache lacks at the current hash.
                     Cache_Adapter.Open (Cache, Work & "/_tags_cache.bin");
                     for Item of All_Files loop
                        declare
                           File    : constant String := To_String (Item);
                           Content : Unbounded_String;
                           Got     : Boolean;
                        begin
                           Present.Include (File);
                           if not Core.Enumerate.Is_Noise (File)
                             and then Support.Has_Usable_Extension
                               (File, Usable)
                           then
                              Support.Read_File
                                (Root & "/" & File, 64 * 1_024 * 1_024,
                                 Content, Got);
                              if Got then
                                 Requested.Append
                                   (Cache_Adapter.Path_Hash'
                                      (Path => Item,
                                       Hash =>
                                         Core.Hashing.Blob_Hash
                                           (To_String (Content))));
                              else
                                 Present.Exclude (File);
                              end if;
                           end if;
                        end;
                     end loop;
                     case Tags_Cache.Backfill_Detailed
                       (Env, Root, Cache, Requested)
                     is
                        when Tags_Cache.Done =>
                           null;
                        when Tags_Cache.Could_Not_Tag =>
                           Complain (Env, Prog & ": tagging failed" & LF);
                           return 1;
                        when Tags_Cache.Could_Not_Commit =>
                           Complain
                             (Env,
                              Prog & ": tags cache write failed (non-fatal)" &
                              LF);
                     end case;
                     Drop_Gone (Env, Cache, Present);
                     Write_Refs (Cache, Refs_Path, Defined);
                     Adapters.Dir_Lock.Renew (Lock);

                     --  Tests are set aside so they never form or tip a
                     --  cluster, and attached at the end.
                     for Item of All_Files loop
                        if Core.Rank.Is_Test (To_String (Item)) then
                           Tests.Append (Item);
                        else
                           Sources.Append (Item);
                        end if;
                     end loop;

                     declare
                        Declared_Ns : constant Links.Path_Sets.Map :=
                          Declared.Namespaces (Env, Root, Sources);
                        Keyed       : Clustering.Keyed_File_Vectors.Vector;
                        Cut_Groups  : Clustering.Group_Vectors.Vector;
                        Split       : Clustering.Group_Vectors.Vector;
                     begin
                        for Item of Sources loop
                           Keyed.Append
                             (Clustering.Keyed_File'
                                (Path => Item,
                                 Key  =>
                                   To_Unbounded_String
                                     (Clustering.Group_Key
                                        (To_String (Item)))));
                        end loop;
                        Cut_Groups := Clustering.Cut (Keyed);
                        declare
                           Weights : constant Links.Partition_Edges.Map :=
                             Stem_Edges (Refs_Path, Cut_Groups);
                        begin
                           for G of Cut_Groups loop
                              if G.Flat then
                                 declare
                                    Key : constant String := To_String (G.Key);
                                 begin
                                    Split.Append
                                      (Clustering.Split_Flat
                                         (G,
                                          (if Weights.Contains (Key)
                                           then Weights.Element (Key)
                                           else Links.Edge_Vectors
                                                  .Empty_Vector)));
                                 end;
                              else
                                 Split.Append (G);
                              end if;
                           end loop;
                        end;

                        declare
                           Grouping : constant Clustering.Path_To_Key.Map :=
                             Map_Of (Split);
                           Verdicts :
                             constant Core.Gate.Verdict_Vectors.Vector :=
                             Core.Gate.Judge
                               (Vocab.Group_Words (Env, Cache, Grouping),
                                (Top         => 8,
                                 Unparseable =>
                                   Vocab.Unparseable (Cache, Grouping)));
                           Merged   :
                             constant Clustering.Group_Vectors.Vector :=
                             Clustering.Merge_Flagged
                               (Split, Verdicts,
                                Edges_Over (Refs_Path, Grouping));
                           Final    :
                             constant Clustering.Group_Vectors.Vector :=
                             Clustering.Attach_Tests
                               (Merged, Tests,
                                Refs_Targets (Refs_Path, Merged, Tests),
                                Chains);
                           Covered  : constant Clustering.Coverage :=
                             Clustering.Check_Coverage (Final, All_Files);
                           Index    : Code_Index.Index;
                        begin
                           if not Covered.Ok then
                              declare
                                 Named : Unbounded_String;
                                 Count : Natural := 0;
                              begin
                                 for F of Covered.Uncovered loop
                                    exit when Count = 10;
                                    Append (Named, " " & To_String (F));
                                    Count := Count + 1;
                                 end loop;
                                 for F of Covered.Duplicated loop
                                    exit when Count = 10;
                                    Append (Named, " " & To_String (F));
                                    Count := Count + 1;
                                 end loop;
                                 Complain
                                   (Env,
                                    Prog & ": files not in exactly one " &
                                    "cluster:" & To_String (Named) & LF);
                                 return 1;
                              end;
                           end if;

                           declare
                              Final_Map : constant Clustering.Path_To_Key.Map
                                := Map_Of (Final);
                              Edges : constant Links.Edge_Vectors.Vector :=
                                Edges_Over (Refs_Path, Final_Map);
                              --  A cluster is told by its own code: test
                              --  words (assert, expect) say nothing of it.
                              Source_Map : Clustering.Path_To_Key.Map :=
                                Final_Map;
                              Words : Core.Gate.Group_Words_Vectors.Vector;
                              Ranking : Rank.Pool_Context;
                              Refs    : Adapters.File_Byte_Source.Source;
                              --  Read once, for the clusters' words and,
                              --  summed, the areas'.
                              Vocab_Table : Unbounded_String;

                              function Words_Of
                                (Key : String) return Lists.Vector is
                              begin
                                 for W of Words loop
                                    if To_String (W.Group) = Key then
                                       return W.Words;
                                    end if;
                                 end loop;
                                 return Lists.Vectors.Empty_Vector;
                              end Words_Of;
                           begin
                              for T of Tests loop
                                 Source_Map.Exclude (To_String (T));
                              end loop;
                              Vocab_Table :=
                                To_Unbounded_String
                                  (Vocab.Telling_Words
                                     (Env, Cache, Source_Map, Defined));
                              Words :=
                                Core.Gate.Distinctive_Words
                                  (To_String (Vocab_Table));
                              Rank.Prepare (Env, Root, Ranking);
                              begin
                                 Adapters.File_Byte_Source.Open
                                   (Refs, Refs_Path);
                              exception
                                 when others =>
                                    --  Outside_Uses then finds none.
                                    null;
                              end;
                              for G of Final loop
                                 declare
                                    Key  : constant String :=
                                      To_String (G.Key);
                                    Pool : Lists.Vector;
                                    C    : Code_Index.Cluster;
                                 begin
                                    C.Key       := G.Key;
                                    C.Folder    :=
                                      To_Unbounded_String
                                        (Common_Folder (G.Files));
                                    C.Namespace :=
                                      To_Unbounded_String
                                        (Common_Namespace
                                           (G.Files, Declared_Ns));
                                    C.Name      :=
                                      To_Unbounded_String
                                        (Code_Index.Folder_Name
                                           (Key, Chains));
                                    C.Files     := G.Files;
                                    C.Words     := Words_Of (Key);
                                    C.Entry_Symbols :=
                                      Clustering.Entry_Symbols (Key, Edges);
                                    C.Related   :=
                                      Clustering.Related (Key, Edges);
                                    Pool        :=
                                      Rank.Summary_Pool
                                        (Ranking, Cache,
                                         Without_Tests (G.Files), 3,
                                         Cluster_Key => Key,
                                         Outside     =>
                                           Outside_Uses
                                             (Refs, Key, C.Entry_Symbols,
                                              Final_Map));
                                    for I in 1 .. Natural'Min
                                        (3, Natural (Pool.Length))
                                    loop
                                       C.Reading_Set.Append (Pool (I));
                                    end loop;
                                    Index.Clusters.Append (C);
                                 end;
                              end loop;
                              Add_Areas
                                (To_String (Vocab_Table), Refs_Path, Chains,
                                 Index);
                           end;

                           Index.Boilerplate := Chains;
                           Index.Repo   :=
                             To_Unbounded_String
                               (Repo_Part
                                  (Ada.Directories.Simple_Name (Work)));
                           Index.Branch := Resolved.Branch;
                           Index.Remote := Resolved.Remote;
                           Index.Head   := To_Unbounded_String (Head);
                           Index.Root   := To_Unbounded_String (Root);
                           begin
                              Store.Write
                                (Work, Index,
                                 Core.Timestamps.Built_At
                                   (Env.Clock.Timestamp));
                           exception
                              when others =>
                                 Complain
                                   (Env,
                                    Prog & ": cannot write " &
                                    Store.Path (Work) & LF);
                                 return 1;
                           end;

                           Say
                             (Env,
                              Prog & ": " &
                              Core.Decimal_Image.Image
                                (Natural (Index.Clusters.Length)) &
                              " clusters" & LF);
                           return 0;
                        end;
                     end;
                  end;
               end;
            end;
         end;
      end;
   end Refresh;

end Synapse.Commands.Index_Refresh;
