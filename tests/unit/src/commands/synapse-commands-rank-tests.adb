with Ada.Directories;
with Ada.Strings.Unbounded;
with Synapse.Adapters.Tags_Cache;
with Synapse.Core.Graph_Model;
with Synapse.Core.Tag_Payload;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Repo;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Rank.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   Registry : constant String :=
     "{""ext"": {""repo"": ""u"", ""scope"": ""s""}}";

   function Definitions
     (Count : Natural) return Core.Tag_Payload.Tag_Vectors.Vector
   is
      Result : Core.Tag_Payload.Tag_Vectors.Vector;
   begin
      for I in 1 .. Count loop
         Result.Append
           (Core.Graph_Model.Tag'
              (Name       => To_Unbounded_String ("n"),
               Kind       => To_Unbounded_String ("function"),
               Which      => Core.Graph_Model.Def, Line => I,
               Expression => To_Unbounded_String ("e")));
      end loop;
      Result.Append
        (Core.Graph_Model.Tag'
           (Name       => To_Unbounded_String ("r"),
            Kind       => To_Unbounded_String ("call"),
            Which      => Core.Graph_Model.Ref, Line => 9,
            Expression => To_Unbounded_String ("e")));
      return Result;
   end Definitions;

   --  A repository of code files of known sizes, and a cache that says how
   --  many definitions each holds.
   procedure Setup (F : aliased in out Fixture; Dir : Scratch) is
      Cache   : Synapse.Adapters.Tags_Cache.Cache;
      Updates : Synapse.Adapters.Tags_Cache.Update_Vectors.Vector;
      Hash    : constant Core.Graph_Model.Hash := [others => 1];

      procedure Add
        (Name : String; Count : Natural; Unsupported : Boolean := False)
      is
      begin
         Updates.Append
           (Synapse.Adapters.Tags_Cache.Update'
              (Path  => To_Unbounded_String (Name),
               Which =>
                 (Hash        => Hash,
                  Tags        =>
                    To_Unbounded_String
                      (Core.Tag_Payload.Encode (Definitions (Count))),
                  Unsupported => Unsupported)));
      end Add;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_Config (Dir, "synapse-grammars.conf", Registry);
      Put_File (Dir, "src/big.ext", [1 .. 1_000 => 'x']);
      Put_File (Dir, "src/dense.ext", [1 .. 100 => 'x']);
      Put_File (Dir, "src/plain.ext", [1 .. 500 => 'x']);
      Put_File (Dir, "src/engine_test.ext", [1 .. 100 => 'x']);
      Put_File (Dir, "src/empty.ext", "");
      Put_File (Dir, "src/odd.ext", [1 .. 100 => 'x']);
      Put_File (Dir, "src/Widget.decl", "x");
      Put_File (Dir, "src/WidgetHandler.ext", [1 .. 100 => 'x']);
      Commit_All (Dir);
      Ada.Directories.Create_Path (Path (Dir, Synapse.Test_Repo.Work_Rel));
      Add ("src/big.ext", 2);
      Add ("src/dense.ext", 3);
      Add ("src/engine_test.ext", 5);
      Add ("src/odd.ext", 7, True);
      Synapse.Adapters.Tags_Cache.Open
        (Cache, Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"));
      declare
         Written : constant Natural :=
           Synapse.Adapters.Tags_Cache.Commit
             (Cache, Updates, Core.Text_Lists.Vectors.Empty_Vector);
         pragma Unreferenced (Written);
      begin
         null;
      end;
   end Setup;

   function Paths_Of (Text : String) return Lists.Vector is
      Result : Lists.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'Range loop
         if Text (I) = LF then
            Result.Append (To_Unbounded_String (Text (Start .. I - 1)));
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Paths_Of;

   --  Summary_Pool over the fixture's cache, one path a line.
   function Pool
     (F : aliased in out Fixture; Dir : Scratch; Listing : String;
      Top : Natural) return String
   is
      Cache  : Synapse.Adapters.Tags_Cache.Cache;
      Result : Unbounded_String;
   begin
      Synapse.Adapters.Tags_Cache.Open
        (Cache, Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"));
      for Item of Summary_Pool
        (Env (F), Repo (Dir), Cache, Paths_Of (Listing), Top)
      loop
         Append (Result, Item & LF);
      end loop;
      return To_String (Result);
   end Pool;

   --  The context form of Summary_Pool over the fixture's cache, all of it,
   --  one path a line.
   function Cluster_Pool
     (F           : aliased in out Fixture; Dir : Scratch; Listing : String;
      Cluster_Key : String; Outside : Core.Clustering.Path_Counts.Map)
      return String
   is
      Cache  : Synapse.Adapters.Tags_Cache.Cache;
      Ctx    : Pool_Context;
      Result : Unbounded_String;
   begin
      Synapse.Adapters.Tags_Cache.Open
        (Cache, Path (Dir, Synapse.Test_Repo.Work_Rel & "/_tags_cache.bin"));
      Prepare (Env (F), Repo (Dir), Ctx);
      for Item of Summary_Pool
        (Ctx, Cache, Paths_Of (Listing), 0, Cluster_Key, Outside)
      loop
         Append (Result, Item & LF);
      end loop;
      return To_String (Result);
   end Cluster_Pool;

   procedure Summary_Pool_Orders_Code_By_Definitions_Per_Kilobyte
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      declare
         Got : constant String :=
           Pool
             (F, Dir,
              "src/big.ext" & LF & "src/dense.ext" & LF & "src/plain.ext" &
              LF & "src/odd.ext" & LF & "src/empty.ext" & LF &
              "src/gone.ext" & LF,
              0);
      begin
         Assert
           (Got =
            "src/dense.ext" & LF & "src/big.ext" & LF & "src/odd.ext" & LF &
            "src/plain.ext" & LF,
            "denser first, ties by path, empty and missing left out: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Orders_Code_By_Definitions_Per_Kilobyte;

   procedure Summary_Pool_Ranks_Declarative_Files_By_Their_Consumers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      declare
         Got : constant String := Pool (F, Dir, "src/Widget.decl" & LF, 0);
      begin
         Assert
           (Got = "src/WidgetHandler.ext" & LF, "the consumer: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Ranks_Declarative_Files_By_Their_Consumers;

   procedure Summary_Pool_Top_Cuts_Each_Tier (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      declare
         Got : constant String :=
           Pool
             (F, Dir,
              "src/Widget.decl" & LF & "src/big.ext" & LF & "src/dense.ext" &
              LF & "src/engine_test.ext" & LF & "src/plain.ext" & LF,
              2);
      begin
         Assert
           (Got =
            "src/engine_test.ext" & LF & "src/dense.ext" & LF &
            "src/WidgetHandler.ext" & LF,
            "two code files, then the consumer: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Top_Cuts_Each_Tier;

   procedure Summary_Pool_Is_Empty_Without_A_Registry
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      Put_Config (Dir, "synapse-grammars.conf", "not json");
      Assert
        (Pool (F, Dir, "src/big.ext" & LF, 0) = "", "nothing to rank by");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Is_Empty_Without_A_Registry;

   procedure Summary_Pool_Puts_Files_Named_After_The_Cluster_First
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Outside : Core.Clustering.Path_Counts.Map;
   begin
      Setup (F, Dir);
      --  Not in the cache, so it has the lowest density there is.
      Put_File (Dir, "src/big-part.ext", [1 .. 100 => 'x']);
      Outside.Insert ("src/dense.ext", 9);
      Outside.Insert ("src/big-part.ext", 4);
      declare
         Got : constant String :=
           Cluster_Pool
             (F, Dir,
              "src/dense.ext" & LF & "src/engine_test.ext" & LF &
              "src/big-part.ext" & LF & "src/big.ext" & LF,
              "src#big", Outside);
      begin
         Assert
           (Got =
            "src/big.ext" & LF & "src/big-part.ext" & LF & "src/dense.ext" &
            LF & "src/engine_test.ext" & LF,
            "the exact name, the prefixed one, then the rest: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Puts_Files_Named_After_The_Cluster_First;

   procedure Summary_Pool_Orders_The_Rest_By_Outside_Use
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Outside : Core.Clustering.Path_Counts.Map;
   begin
      Setup (F, Dir);
      Outside.Insert ("src/plain.ext", 3);
      Outside.Insert ("src/big.ext", 1);
      Outside.Insert ("src/dense.ext", 1);
      --  The declarative tier looks at neither the name nor the count.
      Outside.Insert ("src/WidgetHandler.ext", 9);
      declare
         Got : constant String :=
           Cluster_Pool
             (F, Dir,
              "src/Widget.decl" & LF & "src/big.ext" & LF & "src/dense.ext" &
              LF & "src/engine_test.ext" & LF & "src/plain.ext" & LF,
              "src#WidgetHandler", Outside);
      begin
         Assert
           (Got =
            "src/plain.ext" & LF & "src/dense.ext" & LF & "src/big.ext" & LF &
            "src/engine_test.ext" & LF & "src/WidgetHandler.ext" & LF,
            "most used, equal counts by density, unused, then the consumer: " &
            Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Orders_The_Rest_By_Outside_Use;

   procedure Summary_Pool_Orders_Equal_Files_By_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Outside : Core.Clustering.Path_Counts.Map;

      --  None of the three has a definition in the cache.
      Want : constant String :=
        "src/WidgetHandler.ext" & LF & "src/odd.ext" & LF & "src/plain.ext" &
        LF;
   begin
      Setup (F, Dir);
      Outside.Insert ("src/WidgetHandler.ext", 2);
      Outside.Insert ("src/odd.ext", 2);
      Outside.Insert ("src/plain.ext", 2);
      Assert
        (Cluster_Pool
           (F, Dir,
            "src/plain.ext" & LF & "src/odd.ext" & LF &
            "src/WidgetHandler.ext" & LF,
            "src#bus", Outside) = Want,
         "by path, listed backwards");
      Assert
        (Cluster_Pool (F, Dir, Want, "src#bus", Outside) = Want,
         "by path, listed in order");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Summary_Pool_Orders_Equal_Files_By_Path;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Rank");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Summary_Pool_Orders_Code_By_Definitions_Per_Kilobyte'Access,
         "Summary pool orders code by definitions per kilobyte");
      Register_Routine
        (T, Summary_Pool_Ranks_Declarative_Files_By_Their_Consumers'Access,
         "Summary pool ranks declarative files by their consumers");
      Register_Routine
        (T, Summary_Pool_Top_Cuts_Each_Tier'Access,
         "Summary pool top cuts each tier");
      Register_Routine
        (T, Summary_Pool_Is_Empty_Without_A_Registry'Access,
         "Summary pool is empty without a registry");
      Register_Routine
        (T, Summary_Pool_Puts_Files_Named_After_The_Cluster_First'Access,
         "Summary pool puts files named after the cluster first");
      Register_Routine
        (T, Summary_Pool_Orders_The_Rest_By_Outside_Use'Access,
         "Summary pool orders the rest by outside use");
      Register_Routine
        (T, Summary_Pool_Orders_Equal_Files_By_Path'Access,
         "Summary pool orders equal files by path");
   end Register_Tests;

end Synapse.Commands.Rank.Tests;
