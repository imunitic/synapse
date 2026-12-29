with Ada.Strings.Fixed;

with AUnit.Assertions;

package body Synapse.Brain.Personalities.Tests is

   use AUnit.Assertions;
   use type Maybe_Change;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Seed_Text : constant String := "Dry, curious and fond of old maps.";
   A_Trait   : constant String := "Tells a bug as if it were a small crime.";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Two_Digits (N : Natural) return String is
      Image : constant String := Integer'Image (100 + N);
   begin
      return Image (Image'Last - 1 .. Image'Last);
   end Two_Digits;

   --  Noon of a day in December 2026.
   function Noon (Day : Positive) return String is
     ("2026-12-" & Two_Digits (Day) & "T12:00:00Z");

   function Episode (Number : Positive) return Unbounded_String is
     (+Fragments.Episode_Source ("one", "s-" & Two_Digits (Number)));

   --  A personality that was seeded on the first of December.
   function Seeded_Only return Change_Vectors.Vector is
     ([Change'
         (Kind    => Seeded,
          At_Time => +Noon (1),
          Id      => +Id_For (Seed_Text),
          Text    => +Seed_Text,
          others  => <>)]);

   --  Notices Text, or the trait Id, at noon of Day, and gives what was added.
   function Seen
     (Changes : in out Change_Vectors.Vector;
      Text    : String;
      Day     : Positive;
      Number  : Positive;
      Id      : String                           := "";
      How     : Adapters.Brain_Settings.Eviction :=
        Adapters.Brain_Settings.Oldest) return Change_Vectors.Vector
   is
      Added : Change_Vectors.Vector;
   begin
      Notice
        (Changes,
         [Sighting'
            (Id      => +Id,
             Text    => +Text,
             Episode => Episode (Number),
             Shown   => +Noon (Day))],
         Noon (Day),
         How,
         Added);
      return Added;
   end Seen;

   procedure See
     (Changes : in out Change_Vectors.Vector;
      Text    : String;
      Day     : Positive;
      Number  : Positive)
   is
      Added : constant Change_Vectors.Vector :=
        Seen (Changes, Text, Day, Number);
   begin
      Assert (not Added.Is_Empty, "is noticed: " & Text);
   end See;

   --  Lets Text enter on the third of three days from First on.
   procedure Let_Enter
     (Changes : in out Change_Vectors.Vector; Text : String; First : Positive)
   is
   begin
      for I in 0 .. 2 loop
         See (Changes, Text, First + I, I + 1);
      end loop;
      Assert
        (State_Of (Changes).Traits (1).Text = Text, "has entered: " & Text);
   end Let_Enter;

   --  A seed and as many traits as there is room for. Trait 1 entered first.
   function Full return Change_Vectors.Vector is
      Result : Change_Vectors.Vector := Seeded_Only;
   begin
      for I in 1 .. Most_Traits - 1 loop
         Let_Enter (Result, "Trait" & I'Image, I);
      end loop;
      Assert
        (State_Of (Result).Traits.Last_Index = Most_Traits, "it is full");
      return Result;
   end Full;

   function Has
     (Items : Trait_Vectors.Vector; Text : String) return Boolean is
     (for some T of Items => T.Text = Text);

   procedure Reset_It
     (Changes : in out Change_Vectors.Vector; Day : Positive; To : String) is
   begin
      Changes.Append
        (Change'
           (Kind => Reset, At_Time => +Noon (Day), To => +To, others => <>));
   end Reset_It;

   --  Checks that only the seed is there, since noon of Day.
   procedure Check_Only_Seed (P : Personality; Day : Positive) is
   begin
      Assert (P.Seed = Seed_Text, "the seed is kept");
      Assert (P.Traits.Last_Index = 1, "one trait");
      Assert (P.Traits (1).Is_Seed, "is the seed");
      Assert (P.Traits (1).Text = Seed_Text, "with its text");
      Assert (P.Traits (1).Entered = Noon (Day), "entered");
      Assert (P.Traits (1).Last_Shown = Noon (Day), "last shown");
      Assert (P.Candidates.Is_Empty, "no candidates");
   end Check_Only_Seed;

   ---------------------------------------------------------------------------

   procedure A_Line_There_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Kind in Change_Kind loop
         declare
            C    : constant Change :=
              (Kind    => Kind,
               At_Time => +Noon (3),
               Id      => +"p-00000001",
               Text    => +("Two" & Character'Val (10) & "lines"),
               Episode => Episode (1),
               Shown   => +Noon (2),
               To      => +"2026-12-01");
            Line : constant String := To_Line (C);
         begin
            Assert
              (From_Line (Line) = (Found => True, Value => C),
               "is the same: " & Line);
            Assert
              (Ada.Strings.Fixed.Index (Line, [1 => Character'Val (10)]) = 0,
               "is one line");
            Assert
              (not From_Line (Line (Line'First .. Line'Last - 5)).Found,
               "a line that is cut off is none");
         end;
      end loop;
   end A_Line_There_And_Back;

   procedure A_Line_That_Is_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (not From_Line ("").Found, "empty");
      Assert (not From_Line ("[]").Found, "no object");
      Assert (not From_Line ("{}").Found, "no kind");
      Assert (not From_Line ("{""kind"":""grown""}").Found, "unknown kind");
      Assert
        (not From_Line ("{""kind"":""left"",""id"":1}").Found, "wrong type");
      Assert
        (From_Line ("{""kind"":""left"",""id"":""p-1"",""new"":1}")
         = (Found => True,
            Value => (Kind => Left, Id => +"p-1", others => <>)),
         "an unknown member is ignored");
   end A_Line_That_Is_None;

   procedure The_Seed_Is_The_First_Trait (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Only_Seed (State_Of (Seeded_Only), 1);
   end The_Seed_Is_The_First_Trait;

   procedure Three_Episodes_On_Three_Days (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      Added   : Change_Vectors.Vector;
      State   : Personality;
   begin
      See (Changes, A_Trait, 2, 1);
      See (Changes, A_Trait, 3, 2);
      State := State_Of (Changes);
      Assert (State.Traits.Last_Index = 1, "two episodes are not enough");
      Assert (Has (State.Candidates, A_Trait), "it is a candidate");

      Added := Seen (Changes, "", 4, 3, Id => Id_For (A_Trait));
      Assert (Added.Last_Index = 2, "two changes");
      Assert
        (Added (1).Kind = Noticed and then Added (1).Text = "",
         "noticed, without the text that is known");
      Assert (Added (2).Kind = Entered, "entered");
      State := State_Of (Changes);
      Assert (State.Candidates.Is_Empty, "it is no candidate any more");
      Assert (State.Traits.Last_Index = 2, "beside the seed");
      Assert (State.Traits (1).Text = A_Trait, "the newest is first");
      Assert (not State.Traits (1).Is_Seed, "it is not the seed");
      Assert (State.Traits (1).Entered = Noon (4), "since the third day");
      Assert (State.Traits (1).Last_Shown = Noon (4), "last shown");
      Assert
        (Core.Text_Lists.Vectors."="
           (State.Traits (1).Episodes,
            [Episode (1), Episode (2), Episode (3)]),
         "its episodes");
   end Three_Episodes_On_Three_Days;

   procedure Three_Episodes_On_Two_Days (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
   begin
      See (Changes, A_Trait, 2, 1);
      See (Changes, A_Trait, 2, 2);
      See (Changes, A_Trait, 3, 3);
      Assert (not Has (State_Of (Changes).Traits, A_Trait), "two days");
      See (Changes, A_Trait, 4, 4);
      Assert (Has (State_Of (Changes).Traits, A_Trait), "the third day");
   end Three_Episodes_On_Two_Days;

   procedure A_Episode_Counts_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
   begin
      See (Changes, A_Trait, 2, 1);
      for Day in 3 .. 5 loop
         Assert
           (Seen (Changes, A_Trait, Day, 1).Is_Empty, "nothing is added");
      end loop;
      Assert (Changes.Last_Index = 2, "nothing is kept");
   end A_Episode_Counts_Once;

   procedure The_Longest_Unseen_Goes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Full;
      Added   : Change_Vectors.Vector;
      State   : Personality;
   begin
      --  The seed and the first trait showed again, so the second one is it.
      Added := Seen (Changes, "", 20, 9, Id => Id_For (Seed_Text));
      Assert (Added.Last_Index = 1, "the seed is noticed");
      See (Changes, "Trait 1", 20, 9);
      See (Changes, A_Trait, 20, 1);
      See (Changes, A_Trait, 21, 2);
      Added := Seen (Changes, A_Trait, 22, 3);
      Assert (Added.Last_Index = 3, "three changes");
      Assert
        (Added (2).Kind = Left and then Added (2).Id = Id_For ("Trait 2"),
         "one leaves");
      Assert (Added (3).Kind = Entered, "before the other enters");
      State := State_Of (Changes);
      Assert (State.Traits.Last_Index = Most_Traits, "as many as before");
      Assert (not Has (State.Traits, "Trait 2"), "it is gone");
      Assert (Has (State.Traits, "Trait 1"), "the first is there");
      Assert (Has (State.Traits, Seed_Text), "the seed is there");
   end The_Longest_Unseen_Goes;

   procedure The_Seed_Can_Go (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Full;
      State   : Personality;
   begin
      Let_Enter (Changes, A_Trait, 20);
      State := State_Of (Changes);
      Assert (not Has (State.Traits, Seed_Text), "it is no trait any more");
      Assert (State.Seed = Seed_Text, "but is kept");
   end The_Seed_Can_Go;

   procedure The_First_Goes_On_A_Tie (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Full;
      Added   : Change_Vectors.Vector;
   begin
      for I in 1 .. Most_Traits - 1 loop
         See (Changes, "Trait" & I'Image, 20, 9);
      end loop;
      Added := Seen (Changes, "", 20, 9, Id => Id_For (Seed_Text));
      Assert (Added.Last_Index = 1, "the seed is noticed");
      Let_Enter (Changes, A_Trait, 21);
      Assert
        (not Has (State_Of (Changes).Traits, Seed_Text),
         "the seed was there first");
   end The_First_Goes_On_A_Tie;

   procedure Random_Goes_By_The_Changes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Base : Change_Vectors.Vector := Full;
   begin
      See (Base, A_Trait, 20, 1);
      See (Base, A_Trait, 21, 2);
      for More in 0 .. 1 loop
         declare
            Changes : Change_Vectors.Vector := Base;
            Added   : Change_Vectors.Vector;
            Before  : Personality;
            Place   : Positive;
         begin
            for I in 1 .. More loop
               See (Changes, "Something else", 21, I);
            end loop;
            Before := State_Of (Changes);

            --  The change that notices it counts too.
            Place := (Changes.Last_Index + 1) mod Most_Traits + 1;
            Added :=
              Seen
                (Changes,
                 A_Trait,
                 22,
                 3,
                 How => Adapters.Brain_Settings.Random);
            Assert
              (Added (2).Kind = Left
               and then Added (2).Id = Before.Traits (Place).Id,
               "the one at" & Place'Image);
         end;
      end loop;
   end Random_Goes_By_The_Changes;

   procedure Candidates_Are_Limited (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      State   : Personality;
   begin
      See (Changes, "Candidate 1", 3, 1);
      See (Changes, "Candidate 2", 2, 1);
      for I in 3 .. Most_Candidates loop
         See (Changes, "Candidate" & I'Image, 4, 1);
      end loop;
      Assert
        (State_Of (Changes).Candidates.Last_Index = Most_Candidates,
         "there is room for all");

      --  It showed before all others, but the new one never goes.
      See (Changes, A_Trait, 1, 1);
      State := State_Of (Changes);
      Assert (State.Candidates.Last_Index = Most_Candidates, "no more");
      Assert (State.Candidates (1).Text = A_Trait, "the new one is there");
      Assert (not Has (State.Candidates, "Candidate 2"), "the oldest went");
      Assert (Has (State.Candidates, "Candidate 1"), "the next is there");

      --  It begins again, with its text.
      See (Changes, "Candidate 2", 5, 2);
      State := State_Of (Changes);
      Assert (State.Candidates (1).Text = "Candidate 2", "it is back");
      Assert (State.Candidates (1).Episodes.Last_Index = 1, "from one");
   end Candidates_Are_Limited;

   procedure A_Reset_To_The_Seed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
   begin
      Let_Enter (Changes, A_Trait, 2);
      See (Changes, "Something else", 5, 1);
      Reset_It (Changes, 6, "");
      Check_Only_Seed (State_Of (Changes), 6);

      --  The episodes before it count no more.
      Let_Enter (Changes, A_Trait, 7);
   end A_Reset_To_The_Seed;

   procedure A_Reset_To_A_Date (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      Then_It : Personality;
   begin
      Let_Enter (Changes, A_Trait, 2);
      See (Changes, "Something else", 4, 1);
      Then_It := State_Of (Changes);
      Let_Enter (Changes, "A later one", 6);

      Reset_It (Changes, 10, "2026-12-05");
      Assert (State_Of (Changes) = Then_It, "as it was, with its candidate");

      See (Changes, "Something else", 11, 2);
      Assert
        (State_Of (Changes).Candidates (1).Episodes.Last_Index = 2,
         "and goes on from there");

      Reset_It (Changes, 12, "2026-11-30");
      Assert (State_Of (Changes).Seed = "", "there was none yet");
   end A_Reset_To_A_Date;

   procedure A_Reset_After_A_Reset (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      Grown   : Personality;
   begin
      Let_Enter (Changes, A_Trait, 2);
      Grown := State_Of (Changes);
      Reset_It (Changes, 6, "");
      Reset_It (Changes, 7, "2026-12-05");
      Assert (State_Of (Changes) = Grown, "before the first reset");
      Reset_It (Changes, 8, "2026-12-06");
      Check_Only_Seed (State_Of (Changes), 6);
      Reset_It (Changes, 9, "2026-12-07");
      Assert (State_Of (Changes) = Grown, "what the second one gave");
      Reset_It (Changes, 10, "");
      Check_Only_Seed (State_Of (Changes), 10);
   end A_Reset_After_A_Reset;

   procedure What_Cannot_Be_A_Trait (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;

      procedure Check_Left_Out (Text : String; Id : String := "") is
      begin
         Assert
           (Seen (Changes, Text, 2, 1, Id => Id).Is_Empty,
            "is left out: " & Text & Id);
      end Check_Left_Out;
   begin
      Check_Left_Out ("Log in with password=made-up.");
      Check_Left_Out (" ");
      Check_Left_Out ([1 .. Largest_Trait + 1 => 'a']);
      Check_Left_Out (A_Trait, Id => "p-00000000");
      Assert (Changes.Last_Index = 1, "nothing is kept");
      See (Changes, [1 .. Largest_Trait => 'a'], 2, 1);

      Assert (Why_No_Seed ("password=made-up") /= "", "a secret");
      Assert (Why_No_Seed ("") /= "", "an empty seed");
      Assert
        (Why_No_Seed ([1 .. Largest_Seed + 1 => 'a']) /= "", "a long seed");
      Assert (Why_No_Seed ([1 .. Largest_Seed => 'a']) = "", "fits");
   end What_Cannot_Be_A_Trait;

   procedure Nothing_Without_A_Seed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector;
   begin
      Assert (Seen (Changes, A_Trait, 2, 1).Is_Empty, "nothing is added");
      Assert (Changes.Is_Empty, "nothing is kept");
      Assert (State_Of (Changes) = (others => <>), "there is none");
      Reset_It (Changes, 3, "");
      Assert (State_Of (Changes) = (others => <>), "nor after a reset");
   end Nothing_Without_A_Seed;

   ---------------------------------------------------------------------------
   --  The history
   ---------------------------------------------------------------------------

   --  A time in the personality, from noon to noon. It lasts when To is 0.
   function Days (From : Positive; To : Natural := 0) return Span is
     (From => +Noon (From),
      To   => (if To = 0 then Null_Unbounded_String else +Noon (To)));

   procedure Check_Spans
     (C : Course; Expected : Span_Vectors.Vector; What : String)
   is
      use type Span_Vectors.Vector;
   begin
      Assert (C.Spans = Expected, "the spans of " & What);
   end Check_Spans;

   --  The place of the course of Text in H, which has to be there.
   function Place_Of (H : History; Text : String) return Positive is
   begin
      for I in 1 .. H.Traits.Last_Index loop
         if H.Traits (I).What.Text = Text then
            return I;
         end if;
      end loop;
      Assert (False, "has a course: " & Text);
      return 1;
   end Place_Of;

   function Has_Course (H : History; Text : String) return Boolean is
     (for some C of H.Traits => C.What.Text = Text);

   procedure History_Of_A_Seed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      H : constant History := History_Of (Seeded_Only);
   begin
      Assert (H.Seed.What.Text = Seed_Text, "its text");
      Assert (H.Seed.What.Is_Seed, "is the seed");
      Assert (H.Seed.What.Entered = Noon (1), "when it was planted");
      Assert (H.Seed.Stands = Is_In, "is in");
      Assert (H.Seed.Showings.Is_Empty, "has not shown");
      Check_Spans (H.Seed, [Days (1)], "the seed");
      Assert (H.Traits.Is_Empty, "no traits");
      Assert (H.Resets.Is_Empty, "no resets");
   end History_Of_A_Seed;

   procedure History_Of_A_Trait (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Showing_Vectors.Vector;
      Changes : Change_Vectors.Vector := Seeded_Only;
      H       : History;
   begin
      Let_Enter (Changes, A_Trait, 2);
      See (Changes, A_Trait, 6, 4);
      H := History_Of (Changes);
      Assert (H.Traits.Last_Index = 1, "one trait beside the seed");
      Assert (H.Traits (1).Stands = Is_In, "is in");
      Assert (H.Traits (1).What = State_Of (Changes).Traits (1), "as it is");
      Assert
        (H.Traits (1).Showings
         = [(+Noon (2), Episode (1)),
            (+Noon (3), Episode (2)),
            (+Noon (4), Episode (3)),
            (+Noon (6), Episode (4))],
         "its showings, before and after it entered");
      Check_Spans (H.Traits (1), [Days (4)], "the trait");
   end History_Of_A_Trait;

   procedure History_Of_One_That_Comes_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Full;
      Added   : Change_Vectors.Vector;
      H       : History;
   begin
      Added := Seen (Changes, "", 14, 9, Id => Id_For (Seed_Text));
      Assert (Added.Last_Index = 1, "the seed is noticed");
      Let_Enter (Changes, A_Trait, 15);
      H := History_Of (Changes);
      Assert (H.Traits.Last_Index = Most_Traits, "one more than are in");
      Assert (H.Traits (Most_Traits).What.Text = "Trait 1", "it is last");
      Assert (H.Traits (Most_Traits).Stands = Gone, "it left");
      Check_Spans (H.Traits (Most_Traits), [Days (3, 17)], "one that left");

      Let_Enter (Changes, "Trait 1", 20);
      H := History_Of (Changes);
      Assert (H.Traits (1).What.Text = "Trait 1", "it is the newest");
      Assert (H.Traits (1).Stands = Is_In, "it is in again");
      Assert (H.Traits (1).What.Entered = Noon (22), "since it came back");
      Assert (H.Traits (1).Showings.Last_Index = 6, "all its showings");
      Check_Spans
        (H.Traits (1), [Days (3, 17), Days (22)], "one that came back");
   end History_Of_One_That_Comes_Back;

   procedure History_When_The_Seed_Goes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Full;
      H       : History;
   begin
      Let_Enter (Changes, A_Trait, 20);
      H := History_Of (Changes);
      Assert (H.Seed.What.Text = Seed_Text, "it is kept");
      Assert (H.Seed.Stands = Gone, "it left");
      Check_Spans (H.Seed, [Days (1, 22)], "the seed");
      Assert (not Has_Course (H, Seed_Text), "it is not among the traits");

      See (Changes, Seed_Text, 23, 9);
      H := History_Of (Changes);
      Assert (H.Seed.Stands = On_The_Way, "it is noticed again");
      Assert (H.Seed.What.Is_Seed, "and is still the seed");
      Assert (H.Seed.What.Entered = Noon (1), "planted on the first day");
      Assert (not Has_Course (H, Seed_Text), "nor is it now");
   end History_When_The_Seed_Goes;

   procedure History_With_A_Reset_To_The_Seed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      H       : History;
   begin
      Let_Enter (Changes, A_Trait, 2);
      Reset_It (Changes, 6, "");
      H := History_Of (Changes);
      Check_Spans (H.Seed, [Days (1)], "the seed goes on");
      Assert (H.Seed.What.Entered = Noon (1), "when it was planted");
      Assert (H.Traits.Last_Index = 1, "one trait");
      Assert (H.Traits (1).Stands = Gone, "it is gone");
      Check_Spans (H.Traits (1), [Days (4, 6)], "the trait ends");
      Assert (H.Resets.Last_Index = 1, "one reset");
      Assert (H.Resets (1) = Changes.Last_Element, "as it was written");
   end History_With_A_Reset_To_The_Seed;

   procedure History_With_A_Reset_To_A_Date (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      H       : History;
   begin
      Let_Enter (Changes, A_Trait, 2);
      Reset_It (Changes, 6, "");
      See (Changes, A_Trait, 7, 4);
      Reset_It (Changes, 8, "2026-12-05");
      H := History_Of (Changes);
      Assert (H.Traits (1).Stands = Is_In, "it is back");
      Assert (H.Traits (1).What.Entered = Noon (4), "since it first entered");
      Assert
        (H.Traits (1).What.Episodes.Last_Index = 3, "with its old episodes");
      Assert
        (H.Traits (1).Showings.Last_Index = 4,
         "the one between the resets is still a showing");
      Check_Spans (H.Traits (1), [Days (4, 6), Days (8)], "the trait");
      Check_Spans (H.Seed, [Days (1)], "the seed goes on");
      Assert (H.Resets.Last_Index = 2, "two resets");
   end History_With_A_Reset_To_A_Date;

   procedure History_Without_Lost_Candidates (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
   begin
      See (Changes, A_Trait, 2, 1);
      Assert (Has_Course (History_Of (Changes), A_Trait), "on its way");
      Reset_It (Changes, 3, "");
      Assert (History_Of (Changes).Traits.Is_Empty, "dropped by a reset");

      See (Changes, "Candidate 0", 4, 1);
      for I in 1 .. Most_Candidates loop
         See (Changes, "Candidate" & I'Image, 5, 1);
      end loop;
      Assert
        (not Has_Course (History_Of (Changes), "Candidate 0"), "pushed out");
      Assert
        (History_Of (Changes).Traits.Last_Index = Most_Candidates,
         "the others are there");
   end History_Without_Lost_Candidates;

   procedure History_In_Order (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector := Seeded_Only;
      H       : History;

      procedure Check (Place : Positive; Text : String; Stands : Standing) is
      begin
         Assert (Place_Of (H, Text) = Place, Text & " is at" & Place'Image);
         Assert (H.Traits (Place).Stands = Stands, "where it is: " & Text);
      end Check;
   begin
      Let_Enter (Changes, "Left first", 2);
      Reset_It (Changes, 5, "");
      Let_Enter (Changes, "Left last", 6);
      Reset_It (Changes, 9, "");
      Let_Enter (Changes, "In first", 10);
      Let_Enter (Changes, "In last", 11);

      --  Two episodes on two days, two on one day, and three with only one.
      See (Changes, "Closest", 14, 1);
      See (Changes, "Closest", 15, 2);
      See (Changes, "Next", 14, 1);
      See (Changes, "Next", 14, 2);
      See (Changes, "Shown early", 14, 1);
      See (Changes, "Shown late", 16, 1);
      See (Changes, "Noted later", 14, 1);

      H := History_Of (Changes);
      Assert (H.Traits.Last_Index = 9, "nine courses");
      Check (1, "In last", Is_In);
      Check (2, "In first", Is_In);
      Check (3, "Closest", On_The_Way);
      Check (4, "Next", On_The_Way);
      Check (5, "Shown late", On_The_Way);
      Check (6, "Noted later", On_The_Way);
      Check (7, "Shown early", On_The_Way);
      Check (8, "Left last", Gone);
      Check (9, "Left first", Gone);
   end History_In_Order;

   procedure History_And_Next_To_Go (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      State : Personality := State_Of (Full);
   begin
      Assert
        (Next_To_Go (State, Adapters.Brain_Settings.Oldest)
         = Id_For (Seed_Text),
         "the seed has not shown for the longest");
      Assert
        (Next_To_Go (State, Adapters.Brain_Settings.Random) = "",
         "random does not tell");
      State.Traits.Delete_First;
      Assert
        (Next_To_Go (State, Adapters.Brain_Settings.Oldest) = "",
         "there is room");
   end History_And_Next_To_Go;

   procedure History_Of_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changes : Change_Vectors.Vector;
   begin
      Assert (History_Of (Changes) = (others => <>), "no changes");
      Reset_It (Changes, 1, "");
      Assert (History_Of (Changes) = (others => <>), "only a reset");

      Changes := Seeded_Only;
      Let_Enter (Changes, A_Trait, 2);
      Reset_It (Changes, 6, "2026-11-30");
      Assert
        (History_Of (Changes) = (others => <>),
         "after a reset to a day without one");
   end History_Of_Nothing;

   ---------------------------------------------------------------------------

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Personalities");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Line_There_And_Back'Access,
         "Each kind of change is a line and back");
      Register_Routine
        (T, A_Line_That_Is_None'Access, "A line that is no change is none");
      Register_Routine
        (T, The_Seed_Is_The_First_Trait'Access,
         "The seed is the first trait");
      Register_Routine
        (T, Three_Episodes_On_Three_Days'Access,
         "Three episodes on three days let a trait in");
      Register_Routine
        (T, Three_Episodes_On_Two_Days'Access,
         "Three episodes on two days do not");
      Register_Routine
        (T, A_Episode_Counts_Once'Access, "An episode counts once");
      Register_Routine
        (T, The_Longest_Unseen_Goes'Access,
         "A full personality gives up the one not shown for longest");
      Register_Routine
        (T, The_Seed_Can_Go'Access, "The seed can go like any other");
      Register_Routine
        (T, The_First_Goes_On_A_Tie'Access,
         "On a tie the one that entered first goes");
      Register_Routine
        (T, Random_Goes_By_The_Changes'Access,
         "Random picks by the number of changes");
      Register_Routine
        (T, Candidates_Are_Limited'Access, "Candidates are limited");
      Register_Routine
        (T, A_Reset_To_The_Seed'Access, "A reset to the seed");
      Register_Routine (T, A_Reset_To_A_Date'Access, "A reset to a date");
      Register_Routine
        (T, A_Reset_After_A_Reset'Access, "A reset after a reset");
      Register_Routine
        (T, What_Cannot_Be_A_Trait'Access,
         "A secret, an empty and a long text are refused");
      Register_Routine
        (T, Nothing_Without_A_Seed'Access, "Nothing happens without a seed");
      Register_Routine
        (T, History_Of_A_Seed'Access,
         "History: a seed alone");
      Register_Routine
        (T, History_Of_A_Trait'Access,
         "History: a trait that enters");
      Register_Routine
        (T, History_Of_One_That_Comes_Back'Access,
         "History: one that leaves and enters again");
      Register_Routine
        (T, History_When_The_Seed_Goes'Access,
         "History: the seed leaves");
      Register_Routine
        (T, History_With_A_Reset_To_The_Seed'Access,
         "History: a reset to the seed");
      Register_Routine
        (T, History_With_A_Reset_To_A_Date'Access,
         "History: a reset to a date");
      Register_Routine
        (T, History_Without_Lost_Candidates'Access,
         "History: a candidate that is lost has no course");
      Register_Routine
        (T, History_In_Order'Access,
         "History: the order of the traits");
      Register_Routine
        (T, History_And_Next_To_Go'Access,
         "History: the one that goes next");
      Register_Routine
        (T, History_Of_Nothing'Access,
         "History: no personality");
   end Register_Tests;

end Synapse.Brain.Personalities.Tests;
