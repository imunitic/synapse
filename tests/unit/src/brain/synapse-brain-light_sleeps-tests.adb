with Ada.Directories;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lists;
with Synapse.Brain.Memory_Source;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Test_Scratch;

package body Synapse.Brain.Light_Sleeps.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;
   use type Base.Fragment_Maps.Map;
   use type Base.Link_Maps.Map;
   use type Entries.Entry_Kind;
   use type Store.Nap_Result;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   Usual : constant Adapters.Brain_Settings.Settings := (others => <>);

   Today : constant String := "2026-02-01T10:05:00Z";

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Root (Dir : Scratch) return String is (Path (Dir, "work"));

   procedure Add (Dir : Scratch; E : Entries.Item) is
   begin
      Assert (Store.Add (Root (Dir), [E]), "an entry");
   end Add;

   --  A trigger of the fragment Id.
   function Cue
     (Id : String; Terms : Core.Text_Lists.Vector) return Fragments.Trigger
   is
      T : Fragments.Trigger := (Terms => Terms, others => <>);
   begin
      T.Id := +Fragments.Id_For (T, Id);
      return T;
   end Cue;

   --  The fragment "f-" & Name, made on that day of January, with one cue, or
   --  none for "".
   procedure Learn
     (Dir         : Scratch;
      Name, Text  : String;
      Day         : String := "05";
      Word        : String := "";
      From        : String := "episode claude:s0";
      Topic       : String := General;
      Private_One : Boolean := False;
      Version     : String := "")
   is
      F : Fragments.Fragment :=
        (Id         => +("f-" & Name),
         Text       => +Text,
         Source     => +From,
         Topic      => +Topic,
         Is_Private => Private_One,
         Version    => +Version,
         others     => <>);
   begin
      if Word /= "" then
         F.Triggers.Append (Cue ("f-" & Name, [+Word]));
      end if;
      Add
        (Dir,
         (Kind    => Entries.Fragment_Made,
          At_Time => +("2026-01-" & Day & "T10:00:00Z"),
          Made    => F,
          others  => <>));
   end Learn;

   --  The episode uses Target, which the search Found_By found or which it
   --  opened.
   procedure Open
     (Dir : Scratch; Episode, Target : String; Found_By : String := "") is
   begin
      Add
        (Dir,
         (Kind     => Entries.Used,
          Origin   => +"claude",
          Episode  => +Episode,
          Target   => +Target,
          Found_By => +Found_By,
          others   => <>));
   end Open;

   --  The trigger brings Target up so many times, each in an episode.
   procedure Fire
     (Dir : Scratch; Target : String; T : Fragments.Trigger; Times : Positive)
   is
   begin
      for I in 1 .. Times loop
         Add
           (Dir,
            (Kind       => Entries.Fired,
             Origin     => +"claude",
             Episode    => +("fired" & I'Image),
             Target     => +Target,
             Trigger_Id => T.Id,
             others     => <>));
      end loop;
   end Fire;

   procedure Pin (Dir : Scratch; Id : String) is
   begin
      Add (Dir, (Kind => Entries.Pinned, Target => +Id, others => <>));
   end Pin;

   procedure Sleep_Well (Dir : Scratch) is
      Ended : constant Outcome := Run (Root (Dir), Today, [], Usual);
   begin
      Assert
        (Ended.State = Done and then Ended.Problem = "",
         Ended.State'Image & " " & To_String (Ended.Problem));
   end Sleep_Well;

   function Base_Of (Dir : Scratch) return Base.Base is
     (Store.Open (Root (Dir), Usual).Base);

   function Is_There (Dir : Scratch; Name : String) return Boolean is
     (Base_Of (Dir).Fragments.Contains ("f-" & Name));

   function Fragment (Dir : Scratch; Name : String) return Fragments.Fragment
   is (Base_Of (Dir).Fragments ("f-" & Name));

   function Recorded (Dir : Scratch) return Entries.Entry_Vectors.Vector is
      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      Record_File.Read_From (Store.Record_Path (Root (Dir)), 0, Items, Next);
      return Items;
   end Recorded;

   function Count (Dir : Scratch; Kind : Entries.Entry_Kind) return Natural
   is
      Result : Natural := 0;
   begin
      for E of Recorded (Dir) loop
         if E.Kind = Kind then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Count;

   function Report_Path (Dir : Scratch) return String is
     (Store.Report_Path (Root (Dir), "2026-02-01"));

   function Report_Of (Dir : Scratch) return String is
     (Adapters.File_Bytes.Read (Report_Path (Dir), 1_000_000));

   --  Calls Test with a new scratch folder.
   procedure With_Brain (Test : not null access procedure (Dir : Scratch)) is
      Dir : constant Scratch := Make;
   begin
      Test (Dir);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_Brain;

   ---------------------------------------------------------------------------
   --  Joining
   ---------------------------------------------------------------------------

   procedure Three_That_Say_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
      begin
         Learn (Dir, "a", "Lock the file.", Day => "05", Word => "alpha");
         Learn (Dir, "b", "lock file", Day => "07", Word => "beta");
         Learn (Dir, "c", "Lock a file", Day => "06", Word => "gamma");
         Learn (Dir, "d", "File the lock", Day => "08", Word => "delta");
         Learn (Dir, "e", "The.");
         Learn (Dir, "f", "Is that so?");
         Sleep_Well (Dir);
         Assert
           (Is_There (Dir, "b") and then not Is_There (Dir, "a")
            and then not Is_There (Dir, "c"),
            "the newest stays");
         Assert
           (Fragment (Dir, "b").Text = "lock file"
            and then Natural (Fragment (Dir, "b").Triggers.Length) = 3,
            "with its own text and all cues");
         Assert (Is_There (Dir, "d"), "another order");
         Assert
           (Is_There (Dir, "e") and then Is_There (Dir, "f"),
            "nothing but filler words says nothing");
         Assert
           (Has
              (Report_Of (Dir),
               "- ""Lock the file."" (f-a, from episode claude:s0) says the "
               & "same as ""lock file"" (f-b, from episode claude:s0), so "
               & "they are one now."),
            "the report: " & Report_Of (Dir));
         for E of Recorded (Dir) loop
            Assert
              (E.Kind /= Entries.Joined
               or else
                 (E.Origin = "" and then E.Episode = ""
                  and then E.At_Time = Today),
               "whose entry it is");
         end loop;
      end Test;
   begin
      With_Brain (Test'Access);
   end Three_That_Say_The_Same;

   procedure What_Is_Not_Joined (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
      begin
         Learn
           (Dir, "p1", "Use the proxy.", Topic => "one", Private_One => True);
         Learn
           (Dir, "p2", "Use the proxy.", Topic => "two", Private_One => True);

         Learn (Dir, "c1", "Keep the cache.");
         Learn (Dir, "c2", "Keep a cache.");
         Add
           (Dir,
            (Kind   => Entries.Contradiction,
             Target => +"f-c1",
             Other  => +"f-c2",
             others => <>));

         Learn (Dir, "k1", "Ask before a push.");
         Learn (Dir, "k2", "Ask before the push.");
         Pin (Dir, "f-k1");
         Sleep_Well (Dir);
         Assert
           (Count (Dir, Entries.Joined) = 0
            and then Natural (Base_Of (Dir).Fragments.Length) = 6,
            "private ones of two topics, a contradiction and a pin");
      end Test;

      --  The third cannot go into the first, but into the second.
      procedure Test_Next (Dir : Scratch) is
      begin
         Learn (Dir, "v1", "Use it.", Day => "09", Version => "1");
         Learn (Dir, "v2", "Use it", Day => "08", Version => "2");
         Learn (Dir, "v3", "use it", Day => "07", Version => "2");
         --  Without a version it goes into the first.
         Learn (Dir, "v4", "use it!", Day => "06");
         Sleep_Well (Dir);
         Assert
           (Is_There (Dir, "v1") and then Is_There (Dir, "v2")
            and then not Is_There (Dir, "v3")
            and then not Is_There (Dir, "v4"),
            "each version once");
      end Test_Next;

      --  What a join does counts for the next one of the same run.
      procedure Test_Chain (Dir : Scratch) is
      begin
         Learn (Dir, "w1", "Use it.", Day => "09");
         Learn (Dir, "w2", "Use it", Day => "08", Version => "1");
         Learn (Dir, "w3", "use it", Day => "07", Version => "2");
         Sleep_Well (Dir);
         Assert
           (Fragment (Dir, "w1").Version = "1"
            and then not Is_There (Dir, "w2") and then Is_There (Dir, "w3"),
            "the first has a version by then");
         Assert (Count (Dir, Entries.Joined) = 1, "one entry");
      end Test_Chain;
   begin
      With_Brain (Test'Access);
      With_Brain (Test_Next'Access);
      With_Brain (Test_Chain'Access);
   end What_Is_Not_Joined;

   ---------------------------------------------------------------------------
   --  Linking
   ---------------------------------------------------------------------------

   function Brings_Up (Dir : Scratch; From, To : String) return Boolean is
      B : constant Base.Base := Base_Of (Dir);
   begin
      return
        B.Links.Contains ("f-" & To)
        and then B.Links ("f-" & To).Contains ("f-" & From);
   end Brings_Up;

   function Are_Linked (Dir : Scratch; Left, Right : String) return Boolean
   is (Brings_Up (Dir, Left, Right) and then Brings_Up (Dir, Right, Left));

   --  So many episodes, each with its own number from First on, use Target.
   procedure Open_In
     (Dir : Scratch; Target : String; First : Positive; Times : Positive) is
   begin
      for I in First .. First + Times - 1 loop
         Open (Dir, "e" & I'Image, "f-" & Target);
      end loop;
   end Open_In;

   procedure Used_Together (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.");
         Learn (Dir, "b", "Two.");
         Learn (Dir, "note", "Three.", From => "old.md");
         Learn (Dir, "rare", "Four.");
         Learn (Dir, "found", "Five.");
         Learn (Dir, "pin", "Six.");
         Pin (Dir, "f-pin");
         for Episode of Core.Text_Lists.Set'["s1", "s2", "s3"] loop
            Open (Dir, Episode, "f-a");
            Open (Dir, Episode, "f-b");
            Open (Dir, Episode, "f-pin");
            Open (Dir, Episode, "f-found", Found_By => "?");
            Open (Dir, Episode, (if Episode = "s3" then "new.md"
                                 else "old.md"));
            if Episode = "s2" then
               Add
                 (Dir,
                  (Kind   => Entries.Note_Changed,
                   Target => +"old.md",
                   Other  => +"new.md",
                   others => <>));
            end if;
            if Episode /= "s3" then
               Open (Dir, Episode, "f-rare");
               Open (Dir, Episode, "f-rare");
            end if;
         end loop;
         Sleep_Well (Dir);
         Assert (Are_Linked (Dir, "a", "b"), "used in three episodes");
         Assert
           (Are_Linked (Dir, "a", "note")
            and then Are_Linked (Dir, "note", "b"),
            "by the item, also under its new name");
         Assert (not Are_Linked (Dir, "a", "rare"), "only in two");
         Assert (not Are_Linked (Dir, "a", "found"), "found is not used");
         Assert (not Are_Linked (Dir, "a", "pin"), "a pinned one");
         Assert (Count (Dir, Entries.Linked) = 6, "each way once");
         Assert
           (Has
              (Report_Of (Dir),
               "- ""One."" (f-a, from episode claude:s0) brings up ""Two."" "
               & "(f-b, from episode claude:s0) by a single word now"),
            "the report: " & Report_Of (Dir));
      end Test;

      procedure Test_Same_Item (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.", From => "n.md");
         Learn (Dir, "b", "Two.", From => "n.md");
         for Episode of Core.Text_Lists.Set'["s1", "s2", "s3"] loop
            Open (Dir, Episode, "n.md");
         end loop;
         Sleep_Well (Dir);
         Assert (Count (Dir, Entries.Linked) = 0, "two of one item");
      end Test_Same_Item;

      --  One that went into another gives it its uses.
      procedure Test_Joined (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.", Day => "06", From => "one.md");
         Learn (Dir, "gone", "one", Day => "05", From => "gone.md");
         Learn (Dir, "b", "Two.");
         Learn (Dir, "c", "Three.", From => "gone.md");
         Open (Dir, "s1", "f-a");
         Open (Dir, "s2", "f-gone");
         Open (Dir, "s3", "gone.md");
         for Episode of Core.Text_Lists.Set'["s1", "s2", "s3"] loop
            Open (Dir, Episode, "f-b");
            Open (Dir, Episode, "f-c");
         end loop;
         Sleep_Well (Dir);
         Assert (not Is_There (Dir, "gone"), "joined");
         Assert (Are_Linked (Dir, "a", "b"), "the uses of both");
         Assert
           (not Are_Linked (Dir, "a", "c"),
            "it now also stands for the item of the other one");
      end Test_Joined;
   begin
      With_Brain (Test'Access);
      With_Brain (Test_Same_Item'Access);
      With_Brain (Test_Joined'Access);
   end Used_Together;

   procedure How_Strong (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Is_As_Strong (3, 0, 100), "never without");
      Assert (Is_As_Strong (3, 1, 75), "3 of 4");
      Assert (not Is_As_Strong (3, 1, 76), "and no more");
      Assert (Is_As_Strong (3, 3, 50), "as often with as without");
      Assert (not Is_As_Strong (3, 4, 50), "more often without");
      Assert (not Is_As_Strong (0, 0, 1), "never used");
   end How_Strong;

   procedure Often_Without_The_Other (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Both are popular and met three times.
      procedure Test_Chance (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.");
         Learn (Dir, "b", "Two.");
         Open_In (Dir, "a", First => 1, Times => 10);
         Open_In (Dir, "b", First => 8, Times => 10);
         Sleep_Well (Dir);
         Assert (Count (Dir, Entries.Linked) = 0, "3 with and 7 without");
      end Test_Chance;

      procedure Test_One_Way (Dir : Scratch) is
      begin
         Learn (Dir, "rare", "One.");
         Learn (Dir, "often", "Two.");
         Open_In (Dir, "rare", First => 1, Times => 3);
         Open_In (Dir, "often", First => 1, Times => 10);
         Sleep_Well (Dir);
         Assert (Brings_Up (Dir, "rare", "often"), "always with it");
         Assert (not Brings_Up (Dir, "often", "rare"), "mostly without it");
      end Test_One_Way;

      --  What was over before the other one was there says nothing.
      procedure Test_New (Dir : Scratch) is
      begin
         Learn (Dir, "old", "One.");
         Open_In (Dir, "old", First => 1, Times => 10);
         Learn (Dir, "new", "Two.");
         Open_In (Dir, "old", First => 11, Times => 3);
         Open_In (Dir, "new", First => 11, Times => 3);
         Sleep_Well (Dir);
         Assert (Are_Linked (Dir, "old", "new"), "together since then");
      end Test_New;

      procedure Test_Apart_Again (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.");
         Learn (Dir, "b", "Two.");
         Open_In (Dir, "a", First => 1, Times => 3);
         Open_In (Dir, "b", First => 1, Times => 3);
         Sleep_Well (Dir);
         Assert (Are_Linked (Dir, "a", "b"), "linked");

         Open_In (Dir, "a", First => 4, Times => 7);
         Sleep_Well (Dir);
         Assert (Are_Linked (Dir, "a", "b"), "3 of 10 are enough to stay");
         Assert (Count (Dir, Entries.Unlinked) = 0, "nothing was dropped");

         Open_In (Dir, "a", First => 11, Times => 1);
         Sleep_Well (Dir);
         Assert (not Brings_Up (Dir, "a", "b"), "3 of 11 are not");
         Assert (Brings_Up (Dir, "b", "a"), "the other way stays");
         Assert
           (Has (Report_Of (Dir), "(f-a, from episode claude:s0) no longer "
                 & "brings up "),
            "the report: " & Report_Of (Dir));
         Assert (Count (Dir, Entries.Unlinked) = 1, "one entry");

         Sleep_Well (Dir);
         Assert
           (Count (Dir, Entries.Unlinked) = 1
            and then Count (Dir, Entries.Linked) = 2,
            "and it stays so");
      end Test_Apart_Again;
   begin
      With_Brain (Test_Chance'Access);
      With_Brain (Test_One_Way'Access);
      With_Brain (Test_New'Access);
      With_Brain (Test_Apart_Again'Access);
   end Often_Without_The_Other;

   ---------------------------------------------------------------------------
   --  Learning
   ---------------------------------------------------------------------------

   --  An episode searches for Query, which finds the fragment Name, and then
   --  uses it.
   procedure Search_And_Use
     (Dir : Scratch; Name, Query : String; Episode : String := "s1") is
   begin
      Open (Dir, Episode, "f-" & Name, Found_By => Query);
      Open (Dir, Episode, "f-" & Name);
   end Search_And_Use;

   function Cues_Of (Dir : Scratch; Name : String) return Natural is
     (Natural (Fragment (Dir, Name).Triggers.Length));

   procedure A_Search_Becomes_A_Cue (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Core.Text_Lists.Vector;

      procedure Test (Dir : Scratch) is
         Ended : Outcome;
      begin
         Learn (Dir, "a", "One.", Word => "alpha");
         Learn (Dir, "note", "Two.", From => "n.md");
         Search_And_Use
           (Dir, "a", "the gradle daemon of wd-1, the gradle project");
         Open (Dir, "s2", "f-note", Found_By => "zebra crossing");
         Open (Dir, "s2", "n.md");
         Ended := Run (Root (Dir), Today, ["project"], Usual);
         Assert (Ended.State = Done, "it ran");
         Assert (Cues_Of (Dir, "a") = 2, "one more");
         declare
            Learned : constant Fragments.Trigger :=
              Fragment (Dir, "a").Triggers.Last_Element;
         begin
            Assert
              (Learned.Terms = [+"gradle", +"daemon", +"wd-1"],
               "the telling words in their order, without the stopword");
            Assert
              (Learned.Any
               and then Learned.Id = Fragments.Id_For (Learned, "f-a"),
               "for any situation, with its own id");
         end;
         Assert (Cues_Of (Dir, "note") = 1, "used by opening its item");
         Assert
           (Has
              (Report_Of (Dir),
               "- The cue ""gradle, daemon, wd-1"" for ""One."" (f-a, from "
               & "episode claude:s0), because a search with these words found "
               & "it and it was then used."),
            "the report: " & Report_Of (Dir));
      end Test;

      --  The fragment that was found is joined in this run.
      procedure Test_Joined (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.", Day => "06");
         Learn (Dir, "gone", "one", Day => "05");
         Search_And_Use (Dir, "gone", "gradle daemon");
         Sleep_Well (Dir);
         Assert (Cues_Of (Dir, "a") = 1, "the one it went into learns it");
      end Test_Joined;
   begin
      With_Brain (Test'Access);
      With_Brain (Test_Joined'Access);
   end A_Search_Becomes_A_Cue;

   procedure What_Is_Not_Learned (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
         Learned : constant Fragments.Trigger :=
           Cue ("f-dropped", [+"gradle", +"daemon"]);
      begin
         Learn (Dir, "unused", "One.");
         Open (Dir, "s1", "f-unused", Found_By => "gradle daemon");
         Open (Dir, "s2", "f-unused");

         Learn (Dir, "before", "Two.");
         Open (Dir, "s1", "f-before");
         Open (Dir, "s1", "f-before", Found_By => "gradle daemon");

         Learn (Dir, "none", "Three.");
         Search_And_Use (Dir, "none", "this is it");
         Search_And_Use (Dir, "none", "?");

         Learn (Dir, "many", "Four.");
         Search_And_Use
           (Dir, "many", "alpha bravo charlie delta1 echo1 foxtrot");

         Learn (Dir, "secret", "Five.");
         Search_And_Use (Dir, "secret", "daemon password=[secret]");

         Learn (Dir, "known", "Six.", Word => "gradle");
         Search_And_Use (Dir, "known", "gradle daemon");

         Learn (Dir, "dropped", "Seven.");
         Add
           (Dir,
            (Kind       => Entries.Trigger_Dropped,
             Target     => +"f-dropped",
             Trigger_Id => Learned.Id,
             others     => <>));
         Search_And_Use (Dir, "dropped", "gradle daemon");

         Learn (Dir, "pinned", "Eight.");
         Pin (Dir, "f-pinned");
         Search_And_Use (Dir, "pinned", "gradle daemon");

         Learn (Dir, "full", "Nine.");
         for I in 1 .. Most_Cues loop
            Add
              (Dir,
               (Kind        => Entries.Trigger_Set,
                Target      => +"f-full",
                New_Trigger =>
                  Cue ("f-full", [+("word" & Character'Val (96 + I))]),
                others      => <>));
         end loop;
         Search_And_Use (Dir, "full", "gradle daemon");

         Sleep_Well (Dir);
         for Name of
           Core.Text_Lists.Set'
             ["unused", "before", "none", "many", "secret", "dropped",
              "pinned"]
         loop
            Assert (Cues_Of (Dir, Name) = 0, Name);
         end loop;
         Assert (Cues_Of (Dir, "known") = 1, "one that fits already");
         Assert (Cues_Of (Dir, "full") = Most_Cues, "enough cues");
      end Test;

      --  A cue that was dropped before its fragment went into another one.
      procedure Test_Joined (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.", Day => "06");
         Learn (Dir, "gone", "one", Day => "05");
         Search_And_Use (Dir, "gone", "gradle daemon");
         Add
           (Dir,
            (Kind       => Entries.Trigger_Dropped,
             Target     => +"f-gone",
             Trigger_Id => Cue ("f-gone", [+"gradle", +"daemon"]).Id,
             others     => <>));
         Sleep_Well (Dir);
         Assert
           (not Is_There (Dir, "gone") and then Cues_Of (Dir, "a") = 0,
            "it stays away");
      end Test_Joined;
   begin
      With_Brain (Test'Access);
      With_Brain (Test_Joined'Access);
   end What_Is_Not_Learned;

   ---------------------------------------------------------------------------
   --  Letting go
   ---------------------------------------------------------------------------

   procedure Cues_That_Never_Help (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
         Vain : constant Fragments.Trigger := Cue ("f-vain", [+"alpha"]);
      begin
         Learn (Dir, "vain", "One.", Word => "alpha");
         Fire (Dir, "f-vain", Vain, Firings_In_Vain);

         Learn (Dir, "few", "Two.", Word => "alpha");
         Fire (Dir, "f-few", Cue ("f-few", [+"alpha"]), Firings_In_Vain - 1);

         Learn (Dir, "helped", "Three.", Word => "alpha");
         Fire
           (Dir, "f-helped", Cue ("f-helped", [+"alpha"]), Firings_In_Vain);
         Open (Dir, "fired 1", "f-helped");

         Learn (Dir, "pinned", "Four.", Word => "alpha");
         Pin (Dir, "f-pinned");
         Fire
           (Dir, "f-pinned", Cue ("f-pinned", [+"alpha"]), Firings_In_Vain);

         Sleep_Well (Dir);
         Assert
           (Is_There (Dir, "vain") and then Cues_Of (Dir, "vain") = 0,
            "the cue goes and the fragment stays");
         Assert (Cues_Of (Dir, "few") = 1, "not often enough");
         Assert (Cues_Of (Dir, "helped") = 1, "one that helped once");
         Assert (Cues_Of (Dir, "pinned") = 1, "a pinned one");
         Assert
           (Has
              (Report_Of (Dir),
               "- The cue ""alpha"" of ""One."" (f-vain, from episode "
               & "claude:s0), because it came up 10 times and never helped."),
            "the report: " & Report_Of (Dir));

         --  A search with the same words does not bring it back.
         Search_And_Use (Dir, "vain", "alpha");
         Sleep_Well (Dir);
         Assert (Cues_Of (Dir, "vain") = 0, "not learned again");
      end Test;
   begin
      With_Brain (Test'Access);
   end Cues_That_Never_Help;

   ---------------------------------------------------------------------------
   --  The run
   ---------------------------------------------------------------------------

   --  A brain in which every step has something to do.
   procedure Fill (Dir : Scratch) is
   begin
      Learn (Dir, "a", "Lock the file.", Day => "05", Word => "alpha");
      Learn (Dir, "b", "lock file", Day => "07", Word => "beta");
      Learn (Dir, "c", "Three.", Word => "gamma");
      Fire (Dir, "f-c", Cue ("f-c", [+"gamma"]), Firings_In_Vain);
      Learn (Dir, "d", "Four.");
      for Episode of Core.Text_Lists.Set'["s1", "s2", "s3"] loop
         Open (Dir, Episode, "f-a");
         Search_And_Use (Dir, "d", "gradle daemon", Episode);
      end loop;
   end Fill;

   procedure Again_And_Rebuilt (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Lists.List;

      procedure Test (Dir : Scratch) is
         From   : Memory_Source.Memory_Source;
         Before : Entries.Entry_Vectors.Vector;
         Slept  : Base.Base;
         Again  : Base.Base;
         Told   : Unbounded_String;
      begin
         Fill (Dir);
         Sleep_Well (Dir);
         Before := Recorded (Dir);
         Slept := Base_Of (Dir);
         Told := +Report_Of (Dir);
         Assert
           (Count (Dir, Entries.Joined) = 1
            and then Count (Dir, Entries.Linked) = 2
            and then Count (Dir, Entries.Trigger_Set) = 1
            and then Count (Dir, Entries.Trigger_Dropped) = 1,
            "each step did something");
         Assert (Slept.Last_Sleep ("") = "2026-02-01", "the day");
         Assert
           (not Ada.Directories.Exists (Store.Sleep_Lock (Root (Dir))),
            "lock released");

         Assert
           (Store.Run_Nap
              (Root (Dir), From, Today, True, [], Usual) = Store.Done,
            "a rebuild");
         Again := Store.Current_Base (Root (Dir)).Value;
         Assert
           (Again.Fragments = Slept.Fragments
            and then Again.Links = Slept.Links
            and then Again.List = Slept.List,
            "the same fragments, links and list");

         Sleep_Well (Dir);
         Assert
           (Natural (Recorded (Dir).Length) = Natural (Before.Length) + 1
            and then Recorded (Dir).Last_Element.Kind = Entries.Slept,
            "a second run only says that it slept");
         Assert (Report_Of (Dir) = To_String (Told), "and reports nothing");
      end Test;
   begin
      With_Brain (Test'Access);
   end Again_And_Rebuilt;

   procedure Nothing_To_Do (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
      begin
         Learn (Dir, "a", "One.");
         Sleep_Well (Dir);
         Assert (Count (Dir, Entries.Slept) = 1, "it slept");
         Assert
           (not Ada.Directories.Exists (Report_Path (Dir)), "no report");
      end Test;
   begin
      With_Brain (Test'Access);
   end Nothing_To_Do;

   procedure When_It_Cannot_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
         Ended : Outcome := Run ("", Today, [], Usual);
      begin
         Assert
           (Ended.State = Failed and then Ended.Problem /= "", "no root");
         Ended := Run (Root (Dir), Today, [], Usual);
         Assert
           (Ended.State = Failed
            and then not Ada.Directories.Exists (Root (Dir)),
            "no brain, and none is made");
         Ada.Directories.Create_Path (Store.Folder (Root (Dir)));
         Ended := Run (Root (Dir), Today, [], Usual);
         Assert
           (Ended.State = Failed
            and then
              not Ada.Directories.Exists (Store.Record_Path (Root (Dir))),
            "an empty folder is no brain");

         Fill (Dir);
         Ada.Directories.Create_Directory (Store.Sleep_Lock (Root (Dir)));
         Ended := Run (Root (Dir), Today, [], Usual);
         Assert
           (Ended.State = Held and then Ended.Problem = "",
            "another sleep is at work");
         Assert
           (Ada.Directories.Exists (Store.Sleep_Lock (Root (Dir))),
            "its lock is left alone");
         Ada.Directories.Delete_Directory (Store.Sleep_Lock (Root (Dir)));

         Adapters.File_Bytes.Write
           (Store.Base_Path (Root (Dir)), "no base");
         Ended := Run (Root (Dir), Today, [], Usual);
         Assert
           (Ended.State = Failed
            and then Has (To_String (Ended.Problem), "cannot be read"),
            "a base that cannot be read");
         Assert (Count (Dir, Entries.Slept) = 0, "nothing was written");
         Assert
           (not Ada.Directories.Exists (Store.Sleep_Lock (Root (Dir))),
            "lock released");
      end Test;
   begin
      With_Brain (Test'Access);
   end When_It_Cannot_Run;

   procedure A_Report_That_Cannot_Be_Written (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Test (Dir : Scratch) is
         Ended : Outcome;
      begin
         Fill (Dir);
         Ada.Directories.Create_Path (Report_Path (Dir));
         Ended := Run (Root (Dir), Today, [], Usual);
         Assert
           (Ended.State = Done
            and then Ended.Problem = "the report cannot be written",
            "it is said: " & To_String (Ended.Problem));
         Assert (not Is_There (Dir, "a"), "and the sleep counts");
      end Test;
   begin
      With_Brain (Test'Access);
   end A_Report_That_Cannot_Be_Written;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Light_Sleeps");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Three_That_Say_The_Same'Access, "Three that say the same");
      Register_Routine (T, What_Is_Not_Joined'Access, "What is not joined");
      Register_Routine (T, Used_Together'Access, "Used together");
      Register_Routine (T, How_Strong'Access, "How strong a link is");
      Register_Routine
        (T, Often_Without_The_Other'Access, "Often without the other");
      Register_Routine
        (T, A_Search_Becomes_A_Cue'Access, "A search becomes a cue");
      Register_Routine
        (T, What_Is_Not_Learned'Access, "What is not learned");
      Register_Routine
        (T, Cues_That_Never_Help'Access, "Cues that never help");
      Register_Routine
        (T, Again_And_Rebuilt'Access, "A second run and a rebuild");
      Register_Routine (T, Nothing_To_Do'Access, "Nothing to do");
      Register_Routine
        (T, When_It_Cannot_Run'Access, "When it cannot run");
      Register_Routine
        (T, A_Report_That_Cannot_Be_Written'Access,
         "A report that cannot be written");
   end Register_Tests;

end Synapse.Brain.Light_Sleeps.Tests;
