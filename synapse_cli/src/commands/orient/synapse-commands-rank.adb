with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;

with Synapse.Commands.Graph_Support;
with Synapse.Commands.Tagging_Support;
with Synapse.Core.Graph_Model;
with Synapse.Core.Grammar_Registry;
with Synapse.Core.Rank;
with Synapse.Core.Tag_Payload;
with Synapse.Ports.Process_Runner;

package body Synapse.Commands.Rank is

   use Ada.Strings.Unbounded;
   use type Core.Graph_Model.Role;
   use type Core.Rank.Name_Match;
   use type Tagging_Support.Load_Status;

   package Support renames Synapse.Commands.Graph_Support;
   package Tagging renames Synapse.Commands.Tagging_Support;
   package Cache_Adapter renames Synapse.Adapters.Tags_Cache;

   LF : constant Character := Character'Val (10);

   --  One ranked file. The score is a fraction for code and a whole count
   --  for the declarative tier, which leaves Match and Uses at their
   --  defaults.
   type Row is record
      Match : Core.Rank.Name_Match := Core.Rank.Unrelated;
      Uses  : Natural              := 0;
      Score : Long_Float;
      Path  : Unbounded_String;
   end record;

   package Row_Vectors is new Ada.Containers.Vectors (Positive, Row);

   function Better (A, B : Row) return Boolean is
     (if A.Match /= B.Match then A.Match < B.Match
      elsif A.Uses /= B.Uses then A.Uses > B.Uses
      elsif A.Score /= B.Score then A.Score > B.Score
      else A.Path < B.Path);

   package Row_Sorting is new Row_Vectors.Generic_Sorting ("<" => Better);

   function Has_Usable_Extension
     (Path : String; Usable : Lists.Vector) return Boolean renames
     Support.Has_Usable_Extension;

   procedure Split_Code
     (All_Paths     :     Lists.Vector; Usable : Lists.Vector;
      Code, Noncode : out Lists.Vector)
   is
   begin
      Code.Clear;
      Noncode.Clear;
      for Item of All_Paths loop
         if not Usable.Is_Empty
           and then Has_Usable_Extension (To_String (Item), Usable)
         then
            Code.Append (Item);
         else
            Noncode.Append (Item);
         end if;
      end loop;
   end Split_Code;

   --  By name match with Cluster_Key, then by count in Outside, then by
   --  definitions per kilobyte from the cache, which is never written. A path
   --  with no entry, or one no grammar could read, scores zero and stays in
   --  its tier. An empty or missing file is left out.
   function Rank_Code
     (Cache       : in out Cache_Adapter.Cache; Root : String;
      Paths       :        Lists.Vector; Cluster_Key : String;
      Outside     :        Core.Clustering.Path_Counts.Map)
      return Row_Vectors.Vector
   is
      Rows : Row_Vectors.Vector;
   begin
      for Item of Paths loop
         declare
            Path : constant String   := To_String (Item);
            Full : constant String   := Root & "/" & Path;
            Size : Long_Long_Integer := 0;
         begin
            begin
               Size := Long_Long_Integer (Ada.Directories.Size (Full));
            exception
               when others =>
                  Size := -1;
            end;
            if Size > 0 then
               declare
                  Definitions : Natural                            := 0;
                  Entry_Value : constant Cache_Adapter.Maybe_Value :=
                    Cache_Adapter.Get (Cache, Path);
               begin
                  if Entry_Value.Found
                    and then not Entry_Value.Value.Unsupported
                  then
                     for Tag of Core.Tag_Payload.Decode
                       (To_String (Entry_Value.Value.Tags))
                     loop
                        if Tag.Which = Core.Graph_Model.Def then
                           Definitions := Definitions + 1;
                        end if;
                     end loop;
                  end if;
                  --  Rounded to three places before sorting: the output
                  --  never shows a difference below that, so ties are ordered
                  --  by what is printed.
                  Rows.Append
                    (Row'
                       (Match => Core.Rank.Match_Name (Path, Cluster_Key),
                        Uses  =>
                          (if Outside.Contains (Path) then Outside (Path)
                           else 0),
                        Score =>
                          Long_Float'Rounding
                            (Core.Rank.Density (Definitions, Positive (Size)) *
                             1_000.0) /
                          1_000.0,
                        Path  => Item));
               end;
            end if;
         end;
      end loop;
      Row_Sorting.Sort (Rows);
      return Rows;
   end Rank_Code;

   --  Every usable grammar path of the repository, bucketed by module: one
   --  listing shared by every node's declarative ranking.
   function Dsl_Index
     (Env : Environment; Root : String; Usable : Lists.Vector)
      return Module_Maps.Map
   is
      Result : Module_Maps.Map;
      Args   : Lists.Vector;
      Listed : Ports.Process_Runner.Result;
   begin
      Args.Append (To_Unbounded_String ("ls-files"));
      begin
         Listed :=
           Env.Runner.Run
             ("git", Args,
              (Cwd   => To_Unbounded_String (Root), Has_Stdin => False,
               Stdin => Null_Unbounded_String));
      exception
         when Ports.Process_Runner.Process_Failure =>
            return Result;
      end;
      if Listed.Exit_Code /= 0 then
         return Result;
      end if;
      declare
         Whole : constant String := To_String (Listed.Output);
         Start : Positive        := Whole'First;
      begin
         for I in Whole'First .. Whole'Last + 1 loop
            if I > Whole'Last or else Whole (I) = LF then
               declare
                  Last : Natural := I - 1;
               begin
                  if Last >= Start and then Whole (Last) = ASCII.CR then
                     Last := Last - 1;
                  end if;
                  if Last >= Start
                    and then Has_Usable_Extension
                      (Whole (Start .. Last), Usable)
                  then
                     declare
                        Item   : constant Core.Rank.Key :=
                          Core.Rank.Key_Of (Whole (Start .. Last));
                        Module : constant String := To_String (Item.Module);
                     begin
                        if not Result.Contains (Module) then
                           Result.Insert (Module, Key_Vectors.Empty_Vector);
                        end if;
                        Result.Reference (Module).Append (Item);
                     end;
                  end if;
               end;
               Start := I + 1;
            end if;
         end loop;
      end;
      return Result;
   end Dsl_Index;

   --  Which code file consumes each declaration, and how many, searched in
   --  the whole repository and not within the sources: a declaration's
   --  consumer is often outside its node.
   function Rank_Dsl
     (Index : Module_Maps.Map; Declarations : Lists.Vector)
      return Row_Vectors.Vector
   is
      package Served_Maps is new Ada.Containers.Indefinite_Ordered_Maps
        (String, Natural);
      Served : Served_Maps.Map;
      Rows   : Row_Vectors.Vector;
   begin
      for Declaration of Declarations loop
         declare
            Item   : constant Core.Rank.Key :=
              Core.Rank.Key_Of (To_String (Declaration));
            Module : constant String        := To_String (Item.Module);
         begin
            if Length (Item.Stem) >= Core.Rank.Min_Stem
              and then Index.Contains (Module)
            then
               for Candidate of Index (Module) loop
                  if Core.Rank.Consumes (Item, Candidate) then
                     declare
                        Path : constant String := To_String (Candidate.Path);
                     begin
                        if Served.Contains (Path) then
                           Served.Replace (Path, Served (Path) + 1);
                        else
                           Served.Insert (Path, 1);
                        end if;
                     end;
                  end if;
               end loop;
            end if;
         end;
      end loop;
      for Position in Served.Iterate loop
         Rows.Append
           (Row'
              (Score  => Long_Float (Served_Maps.Element (Position)),
               Path   => To_Unbounded_String (Served_Maps.Key (Position)),
               others => <>));
      end loop;
      Row_Sorting.Sort (Rows);
      return Rows;
   end Rank_Dsl;

   procedure Prepare
     (Env : Environment; Repo_Root : String; Ctx : in out Pool_Context)
   is
      Registry      : Core.Grammar_Registry.Registry;
      Registry_Path : Unbounded_String;
      Status        : Tagging.Load_Status;
   begin
      Ctx.Loaded := False;
      Ctx.Usable.Clear;
      Ctx.Index.Clear;
      Ctx.Root := To_Unbounded_String (Repo_Root);
      Tagging.Load_Registry (Env, Registry, Registry_Path, Status);
      if Status /= Tagging.Loaded then
         return;
      end if;
      Ctx.Loaded := True;
      Ctx.Usable := Core.Grammar_Registry.Usable_Extensions (Registry);
      if not Ctx.Usable.Is_Empty then
         Ctx.Index := Dsl_Index (Env, Repo_Root, Ctx.Usable);
      end if;
   end Prepare;

   function Summary_Pool
     (Ctx         :        Pool_Context;
      Cache       : in out Cache_Adapter.Cache;
      Paths       :        Lists.Vector;
      Top         :        Natural;
      Cluster_Key :        String := "";
      Outside     :        Core.Clustering.Path_Counts.Map :=
        Core.Clustering.Path_Counts.Empty_Map) return Lists.Vector
   is
      Result : Lists.Vector;

      procedure Take (Rows : Row_Vectors.Vector) is
         Limit : constant Natural :=
           (if Top = 0 then Natural (Rows.Length)
            else Natural'Min (Top, Natural (Rows.Length)));
      begin
         for I in 1 .. Limit loop
            Result.Append (Rows (I).Path);
         end loop;
      end Take;

      Code, Noncode : Lists.Vector;
   begin
      if not Ctx.Loaded then
         return Result;
      end if;
      Split_Code (Paths, Ctx.Usable, Code, Noncode);
      Take
        (Rank_Code (Cache, To_String (Ctx.Root), Code, Cluster_Key, Outside));
      if not Ctx.Usable.Is_Empty and then not Noncode.Is_Empty then
         Take (Rank_Dsl (Ctx.Index, Noncode));
      end if;
      return Result;
   end Summary_Pool;

   function Summary_Pool
     (Env   :        Environment; Repo_Root : String;
      Cache : in out Cache_Adapter.Cache; Paths : Lists.Vector; Top : Natural)
      return Lists.Vector
   is
      Ctx : Pool_Context;
   begin
      Prepare (Env, Repo_Root, Ctx);
      return Summary_Pool (Ctx, Cache, Paths, Top);
   end Summary_Pool;

end Synapse.Commands.Rank;
