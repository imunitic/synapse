with AUnit.Assertions;

with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;

package body Synapse.Brain.Events.Tests is

   use AUnit.Assertions;
   use type Base.Count;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Note : constant String := "notes/a.md";
   Noon : constant String := "2026-01-31T12:00:00+01:00";
   One  : constant String := "2026-01-31T13:00:00+01:00";
   Two  : constant String := "2026-01-31T14:00:00+01:00";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function A_Trigger (Id, First, Second : String) return Fragments.Trigger is
   begin
      return T : Fragments.Trigger do
         T.Id := +Id;
         T.Terms.Append (+First);
         T.Terms.Append (+Second);
      end return;
   end A_Trigger;

   --  Id of the topic garden, with the triggers t-1 on "red rose" and t-2 on
   --  "old tree".
   function A_Fragment
     (Id : String; Source : String := "") return Fragments.Fragment is
   begin
      return F : Fragments.Fragment do
         F.Id     := +Id;
         F.Text   := +("text of " & Id);
         F.Topic  := +"garden";
         F.Source := +Source;
         F.Triggers.Append (A_Trigger ("t-1", "red", "rose"));
         F.Triggers.Append (A_Trigger ("t-2", "old", "tree"));
      end return;
   end A_Fragment;

   function Made (Id : String; Source : String := "") return Entries.Item is
     (Kind    => Fragment_Made,
      At_Time => +Noon,
      Made    => A_Fragment (Id, Source),
      others  => <>);

   function Firing
     (Id, Trigger : String;
      At_Time     : String := Noon;
      Episode     : String := "s1") return Entries.Item is
     (Kind       => Fired,
      At_Time    => +At_Time,
      Episode    => +Episode,
      Target     => +Id,
      Trigger_Id => +Trigger,
      others     => <>);

   function A_Use
     (Id       : String;
      At_Time  : String := One;
      Episode  : String := "s1";
      Found_By : String := "") return Entries.Item is
     (Kind     => Entries.Used,
      At_Time  => +At_Time,
      Episode  => +Episode,
      Target   => +Id,
      Found_By => +Found_By,
      others   => <>);

   --  An entry of a kind that has two fragments.
   function A_Pair
     (Kind : Entries.Entry_Kind; Id, Other : String) return Entries.Item is
   begin
      return E : Entries.Item (Kind) do
         E.At_Time := +Noon;
         E.Target  := +Id;
         E.Other   := +Other;
      end return;
   end A_Pair;

   --  The events of Items, for a reader that knows the experience e-1.
   function Take_In
     (R : in out Reader; Items : Entries.Entry_Vectors.Vector)
      return Event_Vectors.Vector
   is
      Known : Base.Experience_Maps.Map;
   begin
      Known.Insert
        ("e-1",
         Experiences.Experience'(What => A_Fragment ("e-1"), others => <>));
      return Found : Event_Vectors.Vector do
         Take
           (R, Items, Known, Base.Intention_Maps.Empty_Map, (others => <>),
            Found);
      end return;
   end Take_In;

   --  The only event of E.
   function Take_In (R : in out Reader; E : Entries.Item) return Event is
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Items.Append (E);
      Found := Take_In (R, Items);
      Assert
        (Natural (Found.Length) = 1,
         E.Kind'Image & " gives" & Found.Length'Image & " events");
      return Found.First_Element;
   end Take_In;

   procedure Give_Nothing (R : in out Reader; E : Entries.Item) is
      Items : Entries.Entry_Vectors.Vector;
   begin
      Items.Append (E);
      Assert (Take_In (R, Items).Is_Empty, E.Kind'Image & " gives an event");
   end Give_Nothing;

   --  Works E in without a look at its events.
   procedure Pass (R : in out Reader; E : Entries.Item) is
      Items   : Entries.Entry_Vectors.Vector;
      Ignored : Event_Vectors.Vector;
   begin
      Items.Append (E);
      Ignored := Take_In (R, Items);
   end Pass;

   procedure Check
     (E     : Event;
      Kind  : Event_Kind;
      Id    : String := "";
      Other : String := "";
      Cue   : String := "";
      Query : String := "";
      Topic : String := "garden") is
   begin
      Assert (E.Kind = Kind, "kind: " & Image (E.Kind));
      Assert (E.Id = Id, "id: " & To_String (E.Id));
      Assert (E.Other = Other, "other: " & To_String (E.Other));
      Assert (E.Cue = Cue, "cue: " & To_String (E.Cue));
      Assert (E.Query = Query, "query: " & To_String (E.Query));
      Assert (E.Topic = Topic, "topic: " & To_String (E.Topic));
   end Check;

   procedure Names (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Image (Came_Up) = "came_up", "came_up");
      Assert (Image (Slept) = "slept", "slept");
   end Names;

   procedure What_Comes_Up (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R     : Reader;
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Pass (R, Made ("f-1"));
      Items.Append (Firing ("f-1", "t-1"));
      Items.Append (Firing ("f-1", "t-2"));
      Items.Append (Firing ("f-1", "t-2", Episode => "s2"));
      Items.Append (Firing ("f-1", "", At_Time => One, Episode => "s2"));
      Items.Append (Firing (Note, "t-1"));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 3, "events:" & Found.Length'Image);
      Check (Found (1), Came_Up, "f-1", Cue => "red rose");
      Assert (Found (1).At_Time = Noon, "the time");
      Assert (Found (1).Episode = "s1", "the episode");
      Check (Found (2), Came_Up, "f-1", Cue => "old tree");
      Assert (Found (2).Episode = "s2", "the other episode");
      Check (Found (3), Came_Up, "f-1");
   end What_Comes_Up;

   procedure Where_It_Happened (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
      E : Entries.Item := Firing ("f-1", "t-1");
   begin
      Pass (R, Made ("f-1"));
      E.Topic  := +"kitchen";
      E.Origin := +"claude";
      declare
         Found : constant Event := Take_In (R, E);
      begin
         Check (Found, Came_Up, "f-1", Cue => "red rose", Topic => "kitchen");
         Assert (Found.Origin = "claude", "the origin");
      end;
   end Where_It_Happened;

   procedure What_Is_Used (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
   begin
      Pass (R, Made ("f-1"));
      Check (Take_In (R, A_Use ("f-1")), Used, "f-1");
      Pass (R, Firing ("f-1", "t-1"));
      Pass (R, Firing ("f-1", "t-2", At_Time => One));
      Check (Take_In (R, A_Use ("f-1")), Used, "f-1", Cue => "old tree");
      Check (Take_In (R, A_Use ("f-1", Found_By => "tree")), Used, "f-1");
      Check (Take_In (R, A_Use ("f-1", Episode => "s2")), Used, "f-1");
      Pass (R, Firing ("f-1", "t-1", Episode => ""));
      Check (Take_In (R, A_Use ("f-1", Episode => "")), Used, "f-1");
   end What_Is_Used;

   procedure A_Note_Is_Used (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R     : Reader;
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Pass (R, Made ("f-1", Note));
      Pass (R, Made ("f-2", Note));
      Pass (R, Made ("f-3", "notes/b.md"));
      Pass (R, Made ("f-4"));
      Pass (R, Firing ("f-2", "t-1"));
      Items.Append (A_Use (Note));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 2, "events:" & Found.Length'Image);
      Check (Found (1), Used, "f-1");
      Check (Found (2), Used, "f-2", Cue => "red rose");
      Assert (Story_Of (R, "f-1").Uses = 1, "counted");
      Give_Nothing (R, A_Use ("notes/c.md"));
      Give_Nothing (R, A_Use (""));
   end A_Note_Is_Used;

   procedure A_Sleep_Finds_Uses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  What ends the replay of a session.
      function Ending
        (Episode : String := "s1"; At_Time : String := One)
         return Entries.Item is
        (Kind    => Replayed,
         At_Time => +At_Time,
         Episode => +Episode,
         others  => <>);

      --  The events of a use of f-1 in s1 at One, which Next follows.
      function Uses_Before (Next : Entries.Item) return Natural is
         R     : Reader;
         Items : Entries.Entry_Vectors.Vector;
      begin
         Pass (R, Made ("f-1"));
         Items.Append (A_Use ("f-1"));
         Items.Append (Next);
         return Natural (Take_In (R, Items).Length);
      end Uses_Before;

      R      : Reader;
      Items  : Entries.Entry_Vectors.Vector;
      Found  : Event_Vectors.Vector;
      Lesson : Entries.Item := Made ("f-3");
   begin
      Lesson.At_Time := +One;
      Lesson.Episode := +"s1";
      Pass (R, Made ("f-1"));
      Pass (R, Made ("f-2", Note));
      Pass (R, Firing ("e-1", "t-1"));
      Items.Append (A_Use ("f-1"));
      Items.Append (A_Use (Note));
      Items.Append (A_Use ("e-1"));
      Items.Append (Lesson);
      Items.Append (Ending);
      Items.Append (A_Use ("f-1", Two));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 2, "events:" & Found.Length'Image);
      Check (Found (1), Learned, "f-3");
      Check (Found (2), Used, "f-1");
      Assert (Found (2).At_Time = Two, "the use after the sleep");
      Assert (Story_Of (R, "f-1").Uses = 2, "a fragment is counted");
      Assert (Story_Of (R, "f-2").Uses = 1, "that of a note is counted");
      Assert (Count_Of (R, "t-1") = (1, 1), "the cue helped");

      Assert (Uses_Before (Ending) = 0, "its own replay");
      Assert (Uses_Before (Ending ("s2")) = 1, "that of another session");
      Assert (Uses_Before (Ending (At_Time => Two)) = 1, "a later replay");
      Assert
        (Uses_Before (Firing ("f-1", "t-1", One)) = 2, "a use and a waking");
   end A_Sleep_Finds_Uses;

   procedure What_Is_Asked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Search (Query : String) return Entries.Item is
        (Kind    => Searched,
         At_Time => +Noon,
         Topic   => +"garden",
         Query   => +Query,
         others  => <>);

      function Nothing
        (Query : String; At_Time : String := Noon) return Entries.Item is
        (Kind    => Gap,
         At_Time => +At_Time,
         Topic   => +"garden",
         Query   => +Query,
         others  => <>);

      R     : Reader;
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Items.Append (Search ("moss"));
      Items.Append (Nothing ("moss"));
      Items.Append (Search ("fern"));
      Items.Append (Nothing ("ivy"));
      Items.Append (Search ("reed"));
      Items.Append (Nothing ("reed", One));
      Items.Append (Search ("lily"));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 6, "events:" & Found.Length'Image);
      Check (Found (1), Found_Nothing, Query => "moss");
      Check (Found (2), Asked, Query => "fern");
      Check (Found (3), Found_Nothing, Query => "ivy");
      Check (Found (4), Asked, Query => "reed");
      Check (Found (5), Found_Nothing, Query => "reed");
      Check (Found (6), Asked, Query => "lily");
   end What_Is_Asked;

   procedure What_Comes_And_Goes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
      E : Event;
   begin
      Check (Take_In (R, Made ("f-1")), Learned, "f-1");
      Check
        (Take_In
           (R,
            (Kind => Taken_In, Made => A_Fragment ("f-2", Note),
             others => <>)),
         Learned, "f-2");
      Check (Take_In (R, A_Pair (Retired, "f-1", "f-2")), Corrected, "f-1",
             Other => "f-2");
      Check (Take_In (R, A_Pair (Retired, "f-2", "")), Forgotten, "f-2");
      Pass (R, Made ("f-3", Note));
      Check
        (Take_In (R, A_Pair (Entries.Forgotten, "f-3", Note)),
         Forgotten, "f-3");
      for Kind in Entries.Entry_Kind loop
         if Kind in Entries.Remembered | Stand_Written then
            declare
               Item : Entries.Item (Kind);
            begin
               Item.Target := +"e-1";
               E := Take_In (R, Item);
               Check (E, Remembered, "e-1");
            end;
         end if;
      end loop;
   end What_Comes_And_Goes;

   procedure Cues_Come_And_Go (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      Dropped : constant Entries.Item :=
        (Kind       => Trigger_Dropped,
         Target     => +"f-1",
         Trigger_Id => +"t-3",
         others     => <>);

      R : Reader;
   begin
      Pass (R, Made ("f-1"));
      Check
        (Take_In
           (R,
            (Kind        => Trigger_Set,
             Target      => +"f-1",
             New_Trigger => A_Trigger ("t-3", "wet", "moss"),
             others      => <>)),
         Cue_Added, "f-1", Cue => "wet moss");
      Check (Take_In (R, Dropped), Cue_Dropped, "f-1", Cue => "wet moss");
      Check (Take_In (R, Dropped), Cue_Dropped, "f-1");
   end Cues_Come_And_Go;

   procedure The_Same_Names (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
   begin
      Pass (R, Made ("f-1"));
      Pass (R, Made ("f-2"));
      Check
        (Take_In
           (R, (Kind => Entries.Stopped, Target => +"f-1", others => <>)),
         Stopped, "f-1");
      Check
        (Take_In (R, A_Pair (Entries.Linked, "f-1", "f-2")), Linked, "f-1",
         Other => "f-2");
      Check
        (Take_In (R, A_Pair (Entries.Unlinked, "f-1", "f-2")), Unlinked,
         "f-1", Other => "f-2");
      Check
        (Take_In (R, A_Pair (Entries.Joined, "f-1", "f-2")), Joined, "f-1",
         Other => "f-2");
      Check
        (Take_In
           (R, (Kind => Entries.Pinned, Target => +"f-1", others => <>)),
         Pinned, "f-1");
      Check
        (Take_In
           (R, (Kind => Entries.Unpinned, Target => +"f-1", others => <>)),
         Unpinned, "f-1");
      Check
        (Take_In (R, (Kind => Entries.Slept, others => <>)), Slept,
         Topic => "");
   end The_Same_Names;

   procedure What_Gives_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
   begin
      for Kind in Entries.Entry_Kind loop
         if Kind in Episode_Began | Note_Changed | Contradiction | Replayed
           | Entries.Asked | Condensed | Compared | Stand_Read
         then
            declare
               E : Entries.Item (Kind);
            begin
               Give_Nothing (R, E);
            end;
         end if;
      end loop;
   end What_Gives_Nothing;

   procedure The_Cue_Of_An_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R     : Reader;
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Items.Append (Firing ("e-1", "t-1"));
      Items.Append (Firing ("e-1", "t-2"));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 1, "events:" & Found.Length'Image);
      Check (Found (1), Came_Up, "e-1", Cue => "red rose");
      Assert (Count_Of (R, "t-1") = (1, 0), "fired");
      Assert (Count_Of (R, "t-2") = (1, 0), "the second one fired too");

      Pass (R, A_Use ("e-1", Episode => "s2"));
      Assert (Count_Of (R, "t-1") = (1, 0), "used in another episode");
      Check (Take_In (R, A_Use ("e-1")), Used, "e-1", Cue => "red rose");
      Pass (R, A_Use ("e-1"));
      Assert (Count_Of (R, "t-1") = (1, 1), "helped once");
      Assert (Count_Of (R, "t-2") = (1, 1), "the second one helped too");
      Assert (Count_Of (R, "t-3") = (0, 0), "an unknown one");
   end The_Cue_Of_An_Experience;

   procedure A_Story (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R     : Reader;
      Items : Entries.Entry_Vectors.Vector;
      Found : Event_Vectors.Vector;
   begin
      Assert (Story_Of (R, "f-1") = (others => <>), "nothing yet");
      Items.Append (Made ("f-1"));
      Items.Append (Firing ("f-1", "t-1"));
      Items.Append (A_Use ("f-1", One));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 3, "the first batch");

      Items.Clear;
      Items.Append (A_Use ("f-1", Two));
      Items.Append (Firing ("f-1", "t-2", Two, "s2"));
      Found := Take_In (R, Items);
      Assert (Natural (Found.Length) = 2, "only what is new");
      Check (Found (1), Used, "f-1", Cue => "red rose");
      Assert
        (Story_Of (R, "f-1") = (2, +Two, +Two, +"old tree"), "the story");
   end A_Story;

   procedure A_Joined_Story (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Reader;
   begin
      Pass (R, Made ("f-1"));
      Pass (R, Made ("f-2"));
      Pass (R, Firing ("f-1", "t-1", Noon));
      Pass (R, A_Use ("f-1", Two));
      Pass (R, Firing ("f-2", "t-2", One));
      Pass (R, A_Use ("f-2", One));
      Pass (R, A_Pair (Entries.Joined, "f-1", "f-2"));
      Assert
        (Story_Of (R, "f-1") = (2, +Two, +One, +"old tree"),
         "the later of each");
      Assert (Story_Of (R, "f-2") = (others => <>), "the other one is gone");

      --  The base joins no pinned one.
      Pass (R, Made ("f-3"));
      Pass (R, A_Use ("f-3", Two));
      Pass (R, (Kind => Entries.Pinned, Target => +"f-3", others => <>));
      Pass (R, A_Pair (Entries.Joined, "f-1", "f-3"));
      Assert (Story_Of (R, "f-1").Uses = 2, "not joined");
      Assert (Story_Of (R, "f-3").Uses = 1, "keeps its story");
   end A_Joined_Story;

   procedure A_Story_Starts_Anew (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Something happens to f-1, then Gone takes it away and it is learned
      --  again.
      procedure Check_Anew (Gone : Entries.Item) is
         R    : Reader;
         What : constant String := Gone.Kind'Image;
      begin
         Pass (R, Made ("f-1"));
         Pass (R, Made ("f-2"));
         Pass (R, Firing ("f-1", "t-1"));
         Pass (R, A_Use ("f-1"));
         Pass (R, Firing ("f-2", "t-2"));
         Pass (R, Gone);
         Pass (R, Made ("f-1"));
         Assert (Story_Of (R, "f-1") = (others => <>), What & ": the story");
         Check (Take_In (R, A_Use ("f-1", Two)), Used, "f-1");
         Assert (Story_Of (R, "f-1").Uses = 1, What & ": counts from there");
         Check
           (Take_In (R, A_Use ("f-2", Two)), Used, "f-2", Cue => "old tree");
      end Check_Anew;

      R : Reader;
   begin
      Check_Anew (A_Pair (Entries.Forgotten, "f-1", ""));
      Check_Anew (A_Pair (Retired, "f-1", ""));
      Check_Anew (A_Pair (Entries.Joined, "f-2", "f-1"));

      --  One that is still there goes on.
      Pass (R, Made ("f-1"));
      Pass (R, A_Use ("f-1"));
      Pass (R, Made ("f-1"));
      Assert (Story_Of (R, "f-1").Uses = 1, "made again while it is there");
   end A_Story_Starts_Anew;

   procedure A_Story_After_The_List_Was_Full (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  The uses of f-1 after f-2 pushed it out and it was learned again.
      function Uses_After (Source : String) return Natural is
         R     : Reader;
         Items : Entries.Entry_Vectors.Vector;
         Found : Event_Vectors.Vector;
         Next  : Entries.Item := Made ("f-2");
      begin
         Next.Made.Triggers.Clear;
         Items.Append (Made ("f-1", Source));
         Items.Append (Firing ("f-1", "t-1"));
         Items.Append (A_Use ("f-1"));
         Items.Append (Next);
         Take (R, Items, Base.Experience_Maps.Empty_Map,
               Base.Intention_Maps.Empty_Map, (Size => 1, others => <>),
               Found);
         Assert (not R.B.Fragments.Contains ("f-1"), "it was pushed out");
         Pass (R, Made ("f-1", Source));
         return Story_Of (R, "f-1").Uses;
      end Uses_After;
   begin
      Assert (Uses_After ("") = 0, "its counts are gone");
      Assert (Uses_After (Note) = 1, "its counts are still there");
   end A_Story_After_The_List_Was_Full;

   procedure What_Happens_To_An_Intention (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R        : Reader;
      Intended : Base.Intention_Maps.Map;

      function Of_Intention
        (Kind : Entries.Entry_Kind; Other : String := "") return Entries.Item
      is
      begin
         return E : Entries.Item (Kind) do
            E.At_Time := +Noon;
            E.Topic   := +"kitchen";
            E.Target  := +"i-1";
            if E.Kind = Intention_Done then
               E.Other := +Other;
            end if;
         end return;
      end Of_Intention;

      function Only (E : Entries.Item) return Event is
         Items : Entries.Entry_Vectors.Vector;
         Found : Event_Vectors.Vector;
      begin
         Items.Append (E);
         Take
           (R, Items, Base.Experience_Maps.Empty_Map, Intended,
            (others => <>), Found);
         Assert
           (Natural (Found.Length) = 1,
            E.Kind'Image & " gives" & Found.Length'Image & " events");
         return Found.First_Element;
      end Only;

      Stop : Entries.Item (Entries.Stopped);
   begin
      Intended.Insert
        ("i-1",
         Intentions.Intention'(What => A_Fragment ("i-1"), others => <>));
      Check
        (Only (Of_Intention (Intention_Made)), Remembered, "i-1",
         Topic => "kitchen");
      Check
        (Only (Firing ("i-1", "t-1")), Came_Up, "i-1", Cue => "red rose");
      Assert (Count_Of (R, "t-1") = (1, 0), "its cue is counted");
      Stop.At_Time := +Noon;
      Stop.Target  := +"i-1";
      Check (Only (Stop), Stopped, "i-1");
      Check
        (Only (Of_Intention (Intention_Done, "e-9")), Done, "i-1",
         Other => "e-9", Topic => "kitchen");
      Check
        (Only (Of_Intention (Intention_Done)), Done, "i-1",
         Topic => "kitchen");
      Check
        (Only (Of_Intention (Intention_Dropped)), Forgotten, "i-1",
         Topic => "kitchen");
      Check
        (Only (Of_Intention (Intention_Missed)), Forgotten, "i-1",
         Topic => "kitchen");
      Assert (Image (Done) = "done", "the name of the new event");
   end What_Happens_To_An_Intention;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Events");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Names'Access, "The names of the kinds");
      Register_Routine (T, What_Comes_Up'Access, "What comes up");
      Register_Routine (T, Where_It_Happened'Access, "Where it happened");
      Register_Routine (T, What_Is_Used'Access, "What is used");
      Register_Routine (T, A_Note_Is_Used'Access, "A note is used");
      Register_Routine
        (T, A_Sleep_Finds_Uses'Access, "The uses that a deep sleep finds");
      Register_Routine (T, What_Is_Asked'Access, "What is asked");
      Register_Routine
        (T, What_Comes_And_Goes'Access, "What is learned and forgotten");
      Register_Routine (T, Cues_Come_And_Go'Access, "Cues come and go");
      Register_Routine
        (T, The_Same_Names'Access, "What has the name of its entry");
      Register_Routine
        (T, What_Gives_Nothing'Access, "Entries that give no event");
      Register_Routine
        (T, The_Cue_Of_An_Experience'Access, "The cue of an experience");
      Register_Routine (T, A_Story'Access, "A story over two batches");
      Register_Routine
        (T, A_Joined_Story'Access, "The story of a joined fragment");
      Register_Routine
        (T, A_Story_Starts_Anew'Access,
         "The story of a fragment that is learned again");
      Register_Routine
        (T, A_Story_After_The_List_Was_Full'Access,
         "The story of a fragment that was pushed out");
      Register_Routine
        (T, What_Happens_To_An_Intention'Access,
         "What happens to an intention");
   end Register_Tests;

end Synapse.Brain.Events.Tests;
