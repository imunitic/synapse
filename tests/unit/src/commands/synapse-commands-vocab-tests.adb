with Ada.Strings.Unbounded;
with Synapse.Adapters.Tags_Cache;
with Synapse.Core.Clustering;
with Synapse.Core.Graph_Model;
with Synapse.Core.Tag_Payload;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with AUnit.Assertions;

package body Synapse.Commands.Vocab.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   function Named (Names : String) return Core.Tag_Payload.Tag_Vectors.Vector
   is
      Tags  : Core.Tag_Payload.Tag_Vectors.Vector;
      Start : Positive := Names'First;
   begin
      for I in Names'First .. Names'Last + 1 loop
         if I > Names'Last or else Names (I) = ' ' then
            Tags.Append
              (Core.Graph_Model.Tag'
                 (Name       => To_Unbounded_String (Names (Start .. I - 1)),
                  Kind       => To_Unbounded_String ("function"),
                  Which      => Core.Graph_Model.Def, Line => 1,
                  Expression => To_Unbounded_String ("e")));
            Start := I + 1;
         end if;
      end loop;
      return Tags;
   end Named;

   --  A cache of two modules of code with their own symbols, one shared, and
   --  a file no grammar reads. The groups are the modules, and one more file
   --  of `beta` the cache lacks.
   procedure Setup
     (F      : aliased in out Fixture; Dir : Scratch;
      Cache  :         in out Synapse.Adapters.Tags_Cache.Cache;
      Groups :            out Core.Clustering.Path_To_Key.Map)
   is
      Updates : Synapse.Adapters.Tags_Cache.Update_Vectors.Vector;
      Hash    : constant Core.Graph_Model.Hash := [others => 1];

      procedure Add (Name, Words : String; Unsupported : Boolean := False) is
      begin
         Updates.Append
           (Synapse.Adapters.Tags_Cache.Update'
              (Path  => To_Unbounded_String (Name),
               Which =>
                 (Hash        => Hash,
                  Tags        =>
                    To_Unbounded_String
                      (Core.Tag_Payload.Encode (Named (Words))),
                  Unsupported => Unsupported)));
      end Add;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Add ("alpha/src/a.ext", "startEngine stopEngine shared_helper");
      Add ("alpha/src/b.ext", "startEngine");
      Add ("beta/src/c.ext", "paintCanvas shared_helper");
      Add ("beta/readme.md", "ignoredWords", Unsupported => True);
      Synapse.Adapters.Tags_Cache.Open (Cache, Path (Dir, "_tags_cache.bin"));
      declare
         Written : constant Natural :=
           Synapse.Adapters.Tags_Cache.Commit
             (Cache, Updates, Core.Text_Lists.Vectors.Empty_Vector);
         pragma Unreferenced (Written);
      begin
         null;
      end;
      Groups.Insert ("alpha/src/a.ext", "alpha");
      Groups.Insert ("alpha/src/b.ext", "alpha");
      Groups.Insert ("beta/src/c.ext", "beta");
      Groups.Insert ("beta/readme.md", "beta");
      Groups.Insert ("beta/dist/app.min.ext", "beta");
   end Setup;

   procedure Group_Words_Counts_Words_Of_Symbols_By_Group
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Cache  : Synapse.Adapters.Tags_Cache.Cache;
      Groups : Core.Clustering.Path_To_Key.Map;
   begin
      Setup (F, Dir, Cache, Groups);
      declare
         Got : constant String := Group_Words (Env (F), Cache, Groups);
      begin
         Assert
           (Got =
            "alpha" & HT & "engine" & HT & "3" & LF & "alpha" & HT & "start" &
            HT & "2" & LF & "alpha" & HT & "helper" & HT & "1" & LF &
            "alpha" & HT & "shared" & HT & "1" & LF & "alpha" & HT & "stop" &
            HT & "1" & LF & "beta" & HT & "canvas" & HT & "1" & LF & "beta" &
            HT & "helper" & HT & "1" & LF & "beta" & HT & "paint" & HT & "1" &
            LF & "beta" & HT & "shared" & HT & "1" & LF,
            "words, by group then count then word, none of an unparsed or " &
            "uncached file: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Group_Words_Counts_Words_Of_Symbols_By_Group;

   procedure Unparseable_Names_The_Groups_With_Nothing_Parsed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Cache  : Synapse.Adapters.Tags_Cache.Cache;
      Groups : Core.Clustering.Path_To_Key.Map;
   begin
      Setup (F, Dir, Cache, Groups);
      Assert
        (Unparseable (Cache, Groups).Is_Empty,
         "each group has a parsed file");
      Groups.Replace ("beta/readme.md", "docs");
      Groups.Insert ("docs/gone.md", "docs");
      Assert
        (Core.Text_Lists.Sets."="
           (Unparseable (Cache, Groups), Core.Text_Lists.Sets.To_Set ("docs")),
         "a group of an unsupported file and one the cache lacks");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Unparseable_Names_The_Groups_With_Nothing_Parsed;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Vocab");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Group_Words_Counts_Words_Of_Symbols_By_Group'Access,
         "Group words counts words of symbols by group");
      Register_Routine
        (T, Unparseable_Names_The_Groups_With_Nothing_Parsed'Access,
         "Unparseable names the groups with nothing parsed");
   end Register_Tests;

end Synapse.Commands.Vocab.Tests;
