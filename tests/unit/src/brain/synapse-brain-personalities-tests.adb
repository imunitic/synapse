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
   end Register_Tests;

end Synapse.Brain.Personalities.Tests;
