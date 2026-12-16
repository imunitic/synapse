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

   function Named
     (Names : String; Which : Core.Graph_Model.Role := Core.Graph_Model.Def)
      return Core.Tag_Payload.Tag_Vectors.Vector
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
                  Which      => Which, Line => 1,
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

   --  Telling_Words over one file in the group `g`, with the definitions
   --  Defs and the references Refs, each a list of names separated by spaces
   --  and "" for none. Cached is False for a file the cache lacks.
   function Telling
     (File        : String; Defs : String := ""; Refs : String := "";
      Defined     : Name_Sets.Set := Name_Sets.Empty_Set;
      Unsupported : Boolean := False; Cached : Boolean := True) return String
   is
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Cache   : Synapse.Adapters.Tags_Cache.Cache;
      Groups  : Core.Clustering.Path_To_Key.Map;
      Tags    : Core.Tag_Payload.Tag_Vectors.Vector;
      Updates : Synapse.Adapters.Tags_Cache.Update_Vectors.Vector;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      if Defs /= "" then
         Tags.Append (Named (Defs));
      end if;
      if Refs /= "" then
         Tags.Append (Named (Refs, Core.Graph_Model.Ref));
      end if;
      Updates.Append
        (Synapse.Adapters.Tags_Cache.Update'
           (Path  => To_Unbounded_String (if Cached then File else "other.x"),
            Which =>
              (Hash        => [others => 1],
               Tags        =>
                 To_Unbounded_String (Core.Tag_Payload.Encode (Tags)),
               Unsupported => Unsupported)));
      Synapse.Adapters.Tags_Cache.Open (Cache, Path (Dir, "_tags_cache.bin"));
      declare
         Written : constant Natural :=
           Synapse.Adapters.Tags_Cache.Commit
             (Cache, Updates, Core.Text_Lists.Vectors.Empty_Vector);
         pragma Unreferenced (Written);
      begin
         null;
      end;
      Groups.Insert (File, "g");
      return Got : constant String :=
        Telling_Words (Env (F), Cache, Groups, Defined)
      do
         Remove (Dir);
      end return;
   exception
      when others =>
         Remove (Dir);
         raise;
   end Telling;

   function Row (Word, Count : String) return String
   is ("g" & HT & Word & HT & Count & LF);

   procedure Check (Got, Want, Why : String) is
   begin
      Assert (Got = Want, Why & ": " & Got);
   end Check;

   procedure Telling_Words_Counts_References_To_Defined_Names
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Defined : constant Name_Sets.Set := Name_Sets.To_Set ("sendFrame");
   begin
      Check
        (Telling ("a/x.ext", Refs => "useEffect useEffect",
                  Defined => Defined),
         "", "a library name adds nothing, repeated or not");
      Check
        (Telling ("a/x.ext", Refs => "sendFrame sendframe",
                  Defined => Defined),
         Row ("frame", "1") & Row ("send", "1"),
         "a defined name adds its words, matched with its letter case");
   end Telling_Words_Counts_References_To_Defined_Names;

   procedure Telling_Words_Weighs_A_File_Name_By_Its_Definitions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Many : Unbounded_String;
   begin
      Check
        (Telling ("a/bus.ext", Defs => "openLine openLine shut drop"),
         Row ("bus", "3") & Row ("line", "2") & Row ("open", "2") &
         Row ("drop", "1") & Row ("shut", "1"),
         "once per distinct name");
      for I in 1 .. 25 loop
         Append
           (Many, (if I = 1 then "" else " ") & "v" &
            Character'Val (Character'Pos ('a') + I - 1));
      end loop;
      Check
        (Telling ("a/bus.ext", Defs => To_String (Many)), Row ("bus", "20"),
         "at most twenty");
      Check
        (Telling ("a/bus-to-bus.test.ext", Defs => "shut"),
         Row ("bus", "1") & Row ("shut", "1"),
         "a word twice in a stem counts once, the extension never");
      Check
        (Telling ("a/bus.ext", Refs => "sendFrame",
                  Defined => Name_Sets.To_Set ("sendFrame")),
         Row ("frame", "1") & Row ("send", "1"),
         "a file that defines nothing adds nothing for its name");
   end Telling_Words_Weighs_A_File_Name_By_Its_Definitions;

   procedure Telling_Words_Skips_Files_With_Nothing_Parsed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check
        (Telling ("a/bus.ext", Defs => "shut", Unsupported => True), "",
         "an unsupported file");
      Check
        (Telling ("a/bus.ext", Defs => "shut", Cached => False), "",
         "a file the cache lacks");
   end Telling_Words_Skips_Files_With_Nothing_Parsed;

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
        (T, Telling_Words_Counts_References_To_Defined_Names'Access,
         "Telling words counts references to defined names");
      Register_Routine
        (T, Telling_Words_Weighs_A_File_Name_By_Its_Definitions'Access,
         "Telling words weighs a file name by its definitions");
      Register_Routine
        (T, Telling_Words_Skips_Files_With_Nothing_Parsed'Access,
         "Telling words skips files with nothing parsed");
      Register_Routine
        (T, Unparseable_Names_The_Groups_With_Nothing_Parsed'Access,
         "Unparseable names the groups with nothing parsed");
   end Register_Tests;

end Synapse.Commands.Vocab.Tests;
