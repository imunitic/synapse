with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Brain_Settings;

package body Synapse.Brain.Reports.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Standard.Character := Standard.Character'Val (10);

   At_Time : constant String := "2026-02-01T10:05:00+01:00";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  The lines of S in the report Whole.
   function Part (Whole : String; S : Section) return String is
      Head  : constant String := "## " & Heading (S) & LF & LF;
      First : constant Natural := Ada.Strings.Fixed.Index (Whole, Head);
      Last  : Natural;
   begin
      Assert (First > 0, "there is " & Heading (S));
      Last :=
        Ada.Strings.Fixed.Index
          (Whole, LF & "## ", From => First + Head'Length);
      return
        Whole
          (First + Head'Length
           .. (if Last = 0 then Whole'Last else Last - 1));
   end Part;

   function A_Fragment
     (Name : String; Source : String := ""; Guess : Boolean := False)
      return Fragments.Fragment
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment :=
        (Id     => +("f-" & Name),
         Text   => +("Text of" & LF & Name),
         Source => +Source,
         Guess  => Guess,
         others => <>);
   begin
      T.Id := +("t-" & Name);
      T.Terms.Append (+"git");
      T.Terms.Append (+Name);
      F.Triggers.Append (T);
      return F;
   end A_Fragment;

   function Made (F : Fragments.Fragment) return Entries.Item is
     (Kind => Entries.Fragment_Made, Made => F, others => <>);

   procedure Every_Heading (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      R : Report;

      --  As a sleep run does it: first the report, then the base.
      procedure Happens (E : Entries.Item) is
         Settings : Adapters.Brain_Settings.Settings;
      begin
         Note (R, E, B);
         Base.Apply (B, E, B.Ordinal + 1, Settings);
      end Happens;

      procedure Check (S : Section; Expected : String) is
         Found : constant String := Part (Text (R, "claude", At_Time), S);
      begin
         Assert (Found = Expected & LF, Heading (S) & ": " & Found);
      end Check;

      Changed : Fragments.Fragment := A_Fragment ("a", "episode claude:s1");
   begin
      Happens (Made (A_Fragment ("a", "episode claude:s1")));
      Changed.Text := +"New text";
      Happens (Made (Changed));
      Happens (Made (Changed));
      Check
        (Added,
         "- ""Text of a"" (f-a, from episode claude:s1)." & LF
         & "- ""New text"" (f-a, from episode claude:s1). Before it said "
         & """Text of a"".");

      R := (others => <>);
      Happens (Made (A_Fragment ("dream", "n.md", Guess => True)));
      Check
        (Guessed,
         "- This may be a pattern: ""Text of dream"" (f-dream, from n.md). "
         & "Nobody has checked it, and it goes after three sleep runs unless "
         & "it is used.");

      Happens (Made (A_Fragment ("old", "old.md")));
      Happens (Made (A_Fragment ("new", "new.md")));
      Happens (Made (A_Fragment ("gone", "gone.md")));
      Happens
        ((Kind   => Entries.Contradiction,
          Target => +"f-a",
          Other  => +"f-new",
          others => <>));
      Happens
        ((Kind   => Entries.Retired,
          Target => +"f-old",
          Other  => +"f-new",
          others => <>));
      Check
        (Contradicted,
         "- ""New text"" (f-a, from episode claude:s1) and ""Text of new"" "
         & "(f-new, from new.md) cannot both be right. Please decide: "
         & "correct the note of the wrong one, or give the right text to "
         & "`synapse brain learn --corrects` with its id." & LF
         & "- ""Text of old"" (f-old, from old.md) gave way to ""Text of "
         & "new"" (f-new, from new.md), which was tested later with the same "
         & "version.");
      Check
        (To_Correct,
         "- old.md gave ""Text of old"", which is wrong by now: ""Text of "
         & "new"". Please check the note.");

      Happens
        ((Kind       => Entries.Trigger_Dropped,
          Origin     => +"claude",
          Target     => +"f-new",
          Trigger_Id => +"t-new",
          others     => <>));
      Happens ((Kind => Entries.Retired, Target => +"f-gone", others => <>));
      Happens ((Kind => Entries.Retired, Target => +"f-dream", others => <>));
      Check
        (Dropped,
         "- The cue ""git, new"" of ""Text of new"" (f-new, from new.md), "
         & "because it came up mostly for nothing or has only common words."
         & LF
         & "- ""Text of gone"" (f-gone, from gone.md), because its note no "
         & "longer says so." & LF
         & "- The guess ""Text of dream"" (f-dream, from n.md), because "
         & "nobody used it.");

      declare
         E : Experiences.Experience :=
           (Kind    => Experiences.Stand,
            Changed => +"2026-01-31T09:30:00Z",
            others  => <>);
      begin
         E.What :=
           (Id      => +"e-1",
            Text    => +("Half" & LF & "done."),
            Topic   => +"wd",
            Source  => +"episode claude:s1",
            others  => <>);
         Note_Memory (R, E);
         E.Kind := Experiences.Open_Point;
         E.What.Topic := +"";
         E.What.Title := +"parser tests";
         Note_Memory (R, E);

         E.What.Topic := +"wd";
         Note_Candidate (R, [E, E], E);
         E.What.Topic := +"";
         Note_Candidate (R, [E], E);
      end;
      Check
        (Could_Be_Facts,
         "- About wd these say the same: e-1 of 2026-01-31, e-1 of "
         & "2026-01-31. An episode will be asked whether e-1 is a fact by "
         & "now." & LF
         & "- These say the same: e-1 of 2026-01-31. An episode will be asked "
         & "whether e-1 is a fact by now." & LF & LF
         & "`synapse brain list` shows what they say.");
      Check
        (Remembered,
         "- Where the work stood on 2026-01-31, about wd (e-1, from "
         & "episode claude:s1)." & LF
         & "- An open point of 2026-01-31 (e-1, from episode claude:s1)."
         & LF & LF & "`synapse brain list` shows what they say.");

      Note_Gap (R, "how to" & LF & "## log in");
      Check (Not_Found, "- ""how to ## log in""");

      Note_Correction (R, B, Changed, "Right.");
      Check
        (To_Correct,
         "- old.md gave ""Text of old"", which is wrong by now: ""Text of "
         & "new"". Please check the note.");

      Note_Mistake
        (R, B, Changed, Changed.Triggers.First_Element, Episodes => 6);
      Check
        (Mistakes,
         "- Commands with ""git, a"" failed in 6 episodes. Look at episode "
         & "claude:s1 first: ""New text""");

      Note_Use
        (R, 1_200, 300_000, "token",
         (Notes => 1, Pairs => 3, others => 0), "no");
      Check
        (Used,
         "- The run cost 1200 tokens of the 300000 that were left for the "
         & "day." & LF & "- Left for next time: 1 note, 3 pairs." & LF
         & "- Something went wrong: no");
   end Every_Heading;

   procedure The_Personality (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Personalities;

      Changes : Change_Vectors.Vector :=
        [Change'
           (Kind    => Seeded,
            At_Time => +"2026-01-01T10:00:00Z",
            Id      => +Id_For ("Be" & LF & "curious."),
            Text    => +("Be" & LF & "curious."),
            others  => <>)];
      R       : Report;

      --  The trait Text, noticed in the episode Number on that day of
      --  January, as one write.
      procedure Show (Text : String; Number : Positive) is
         Digit  : constant Standard.Character :=
           Standard.Character'Val (48 + Number);
         Day    : constant String := "2026-01-0" & Digit & "T12:00:00Z";
         Before : constant Personality := State_Of (Changes);
         Added  : Change_Vectors.Vector;
      begin
         Notice
           (Changes,
            [Sighting'
               (Text    => +Text,
                Episode => +("episode claude:s" & Digit),
                Shown   => +Day,
                others  => <>)],
            Day, Adapters.Brain_Settings.Oldest, Added);
         Note_Character (R, Added, Before, State_Of (Changes));
      end Show;

      function Found return String is
        (Part (Text (R, "claude", At_Time), Reports.Character));
   begin
      Show ("Asks why.", 2);
      Show ("Asks why.", 3);
      Assert
        (Found = "The personality did not change." & LF,
         "noticed alone gives no line: " & Found);

      Show ("Asks why.", 4);
      Assert
        (Found
         = "- ""Asks why."" is a part of it now. It showed in episode "
           & "claude:s2, episode claude:s3, episode claude:s4." & LF,
         "one that entered: " & Found);

      --  The seed is the one that has not shown for the longest time, and
      --  after it the first trait.
      for I in 1 .. Most_Traits loop
         R := (others => <>);
         for Number in 5 .. 7 loop
            Show ("Trait" & I'Image, Number);
         end loop;
         if I = Most_Traits - 1 then
            Assert
              (Ada.Strings.Fixed.Index
                 (Found,
                  "- ""Be curious."" is no longer a part of it. It last "
                  & "showed on 2026-01-01. It was the seed, of which nothing "
                  & "is left." & LF)
               > 0,
               "the seed: " & Found);
         end if;
      end loop;
      Assert
        (Ada.Strings.Fixed.Index
           (Found,
            "- ""Asks why."" is no longer a part of it. It last showed on "
            & "2026-01-04." & LF & "- ""Trait")
         > 0,
         "one that left: " & Found);
   end The_Personality;

   procedure An_Empty_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Report;
   begin
      Note_Use (R, 0, 300_000, "token", (others => 0), "");
      declare
         Whole : constant String := Text (R, "codex", At_Time);
      begin
         Assert
           (Ada.Strings.Fixed.Index
              (Whole, "# Sleep run of 2026-02-01, 10:05, with codex" & LF)
            = 1,
            "its day, time and harness: " & Whole);
         for S in Joined .. Learned loop
            Assert
              (Ada.Strings.Fixed.Index (Whole, "## " & Heading (S)) = 0,
               "nothing of a light sleep: " & Heading (S));
         end loop;
         for S in Added .. Character loop
            Assert
              (Part (Whole, S)'Length > 10
               and then Part (Whole, S) (Part (Whole, S)'First) /= '-',
               "a sentence that there is nothing: " & Part (Whole, S));
         end loop;
         Assert
           (Ada.Strings.Fixed.Index
              (Part (Whole, Used), "Nothing was left for next time.") > 0,
            "nothing left");
      end;
   end An_Empty_Run;

   procedure A_Light_Sleep (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      R : Report;

      procedure Happens (E : Entries.Item) is
         Settings : Adapters.Brain_Settings.Settings;
      begin
         Base.Apply (B, E, B.Ordinal + 1, Settings);
      end Happens;

      New_Cue : Fragments.Trigger;
   begin
      Happens (Made (A_Fragment ("a", "a.md")));
      Happens (Made (A_Fragment ("b")));
      Assert
        (Text (R, "", At_Time)
         = "# Light sleep of 2026-02-01, 10:05" & LF
           & LF & "## Joined" & LF & LF
           & "No two fragments said the same." & LF
           & LF & "## Linked" & LF & LF & "Nothing was linked." & LF
           & LF & "## Learned" & LF & LF & "No cue was learned." & LF
           & LF & "## Dropped" & LF & LF & "Nothing was dropped." & LF,
         "without anything: " & Text (R, "", At_Time));

      Note
        (R,
         (Kind   => Entries.Joined,
          Target => +"f-a",
          Other  => +"f-b",
          others => <>),
         B);
      Note
        (R,
         (Kind   => Entries.Linked,
          Target => +"f-a",
          Other  => +"f-b",
          others => <>),
         B);
      Note
        (R,
         (Kind   => Entries.Unlinked,
          Target => +"f-b",
          Other  => +"f-a",
          others => <>),
         B);
      New_Cue.Terms.Append (+"one");
      New_Cue.Terms.Append (+"two");
      Note
        (R,
         (Kind        => Entries.Trigger_Set,
          Target      => +"f-a",
          New_Trigger => New_Cue,
          others      => <>),
         B);
      for I in 1 .. 12 loop
         Happens
           ((Kind       => Entries.Fired,
             Target     => +"f-a",
             Trigger_Id => +"t-a",
             others     => <>));
      end loop;
      Note
        (R,
         (Kind       => Entries.Trigger_Dropped,
          Target     => +"f-a",
          Trigger_Id => +"t-a",
          others     => <>),
         B);
      Assert
        (Text (R, "", At_Time)
         = "# Light sleep of 2026-02-01, 10:05" & LF
           & LF & "## Joined" & LF & LF
           & "- ""Text of b"" (f-b) says the same as ""Text of a"" (f-a, "
           & "from a.md), so they are one now." & LF
           & LF & "## Linked" & LF & LF
           & "- ""Text of a"" (f-a, from a.md) brings up ""Text of b"" "
           & "(f-b) by a single word now, because it is mostly used "
           & "together with it." & LF
           & LF & "## Learned" & LF & LF
           & "- The cue ""one, two"" for ""Text of a"" (f-a, from a.md), "
           & "because a search with these words found it and it was then "
           & "used." & LF
           & LF & "## Dropped" & LF & LF
           & "- ""Text of b"" (f-b) no longer brings up ""Text of a"" "
           & "(f-a, from a.md) by a single word, because it is mostly used "
           & "without it." & LF
           & "- The cue ""git, a"" of ""Text of a"" (f-a, from a.md), "
           & "because it came up 12 times and never helped." & LF,
         "with one of each: " & Text (R, "", At_Time));
   end A_Light_Sleep;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Reports");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Every_Heading'Access, "Every heading");
      Register_Routine
        (T, The_Personality'Access, "What changed in the personality");
      Register_Routine (T, An_Empty_Run'Access, "A run without anything");
      Register_Routine (T, A_Light_Sleep'Access, "A light sleep");
   end Register_Tests;

end Synapse.Brain.Reports.Tests;
