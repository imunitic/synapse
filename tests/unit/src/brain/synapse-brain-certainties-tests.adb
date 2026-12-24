with AUnit.Assertions;

with Synapse.Brain.Entries;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Certainties.Tests is

   use AUnit.Assertions;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Note : constant String := "notes/a.md";

   Early  : constant String := "2026-12-23T09:00:00+01:00";
   Late   : constant String := "2026-12-24T09:00:00+01:00";
   Latest : constant String := "2026-12-25T09:00:00+01:00";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   procedure Apply (B : in out Base.Base; E : Entries.Item) is
   begin
      Base.Apply (B, E, B.Ordinal + 1, (Size => 50, others => <>));
   end Apply;

   --  "f-" with Name is its id. Its one trigger is Cue.
   function A_Fragment
     (Name    : String;
      Source  : String := Note;
      Version : String := "";
      Cue     : String := "hurl") return Fragments.Fragment
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms := Core.Text_Lists.Vectors.To_Vector (+Cue, 1);
      F.Id := +("f-" & Name);
      F.Text := +("Text of " & Name);
      F.Source := +Source;
      F.Version := +Version;
      F.Triggers.Append (T);
      return F;
   end A_Fragment;

   function Of_Episode return Fragments.Fragment is
     (A_Fragment ("a", Source => "episode claude:s1"));

   procedure Learn
     (B : in out Base.Base; F : Fragments.Fragment; At_Time : String := Early)
   is
   begin
      Apply
        (B,
         (Kind    => Fragment_Made,
          At_Time => +At_Time,
          Origin  => +"claude",
          Episode => +"s1",
          Made    => F,
          others  => <>));
   end Learn;

   procedure Use_It (B : in out Base.Base; Episode : String) is
   begin
      Apply
        (B,
         (Kind    => Used,
          Origin  => +"claude",
          Episode => +Episode,
          Target  => +"f-a",
          others  => <>));
   end Use_It;

   procedure Pin (B : in out Base.Base; How : Severity) is
   begin
      Apply
        (B,
         (Kind     => Pinned,
          Target   => +"f-a",
          Severity => How,
          others   => <>));
   end Pin;

   procedure Oppose (B : in out Base.Base; Target, Other : String) is
   begin
      Apply
        (B,
         (Kind   => Entries.Contradiction,
          Target => +Target,
          Other  => +Other,
          others => <>));
   end Oppose;

   --  The mark of the fragment f-a.
   function Mark_Of
     (B     : Base.Base;
      Text  : String := "";
      Here  : String := "";
      State : Situation := Neither) return String is
     (Mark (Of_Fragment (B, B.Fragments ("f-a"), Text, +Here, State)));

   procedure Check (Got, Wanted, Message : String) is
   begin
      Assert (Got = Wanted, Message & ": """ & Got & '"');
   end Check;

   ---------------------------------------------------------------------------

   procedure Each_Reason_Alone (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fragments.Fragment := A_Fragment ("a");

      procedure Expect (Wanted : String; Text : String := "") is
         B : Base.Base;
      begin
         Learn (B, F);
         Check (Mark_Of (B, Text), Wanted, "alone");
      end Expect;
   begin
      Expect ("");
      F.Guess := True;
      Expect ("A guess (from a dream): ");
      F.Foreign := True;
      Expect ("A guess (from a dream; others wrote it): ");
      F.Guess := False;
      Expect ("Check first (others wrote it): ");
      F := A_Fragment ("a", Version => "hurl 6.1");
      Expect
        ("Check first (it holds for version 6.1, not 7.0): ", "hurl 7.0");
      F := Of_Episode;
      Expect ("Check first (learned once): ");
      F.Foreign := True;
      Expect ("Check first (others wrote it; learned once): ");
      F := A_Fragment ("a", Source => "");
      Expect ("Check first (its note is gone): ");
   end Each_Reason_Alone;

   procedure Use_Makes_Sure (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Learn (B, Of_Episode);
      Use_It (B, "s1");
      Use_It (B, "s2");
      Check
        (Mark_Of (B), "Check first (learned once): ",
         "the one that made it does not count");
      Use_It (B, "s3");
      Check (Mark_Of (B), "", "two others");

      B := (others => <>);
      Learn (B, A_Fragment ("a", Source => ""));
      Use_It (B, "s2");
      Check (Mark_Of (B), "Check first (its note is gone): ", "one use");
      Use_It (B, "s3");
      Check (Mark_Of (B), "", "two uses without a note");
   end Use_Makes_Sure;

   procedure A_Changed_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;

      procedure Change (At_Time : String) is
      begin
         B.Items.Include
           (Note,
            Source.Item'
              (Locator => +Note, Changed => +At_Time, others => <>));
      end Change;
   begin
      Learn (B, A_Fragment ("a"), Late);
      Change (Early);
      Check (Mark_Of (B), "", "changed before");
      --  Later as text, but the same moment.
      Change ("2026-12-24T10:00:00+02:00");
      Check (Mark_Of (B), "", "at the same time");
      Change ("");
      Check (Mark_Of (B), "", "no time");
      Change (Latest);
      Check
        (Mark_Of (B), "Check first (its note changed since): ",
         "changed after");
      Learn (B, A_Fragment ("a"), Latest);
      Check (Mark_Of (B), "", "made again");
      Learn (B, A_Fragment ("a"), "");
      Check (Mark_Of (B), "", "made at no time");
   end A_Changed_Note;

   procedure A_Contradiction (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B     : Base.Base;
      Other : Fragments.Fragment := A_Fragment ("b");
   begin
      Learn (B, A_Fragment ("a"));
      Learn (B, Other);
      Learn (B, A_Fragment ("c"));
      Oppose (B, "f-b", "f-a");
      Oppose (B, "f-a", "f-c");
      Check (Mark_Of (B), "A guess (it contradicts f-b): ", "the first");
      Apply (B, (Kind => Retired, Target => +"f-b", others => <>));
      Check (Mark_Of (B), "A guess (it contradicts f-c): ", "the next");
      Apply (B, (Kind => Retired, Target => +"f-c", others => <>));
      Check (Mark_Of (B), "", "the other ones are gone");

      Other.Topic := +"wd";
      Other.Is_Private := True;
      Learn (B, Other);
      Oppose (B, "f-a", "f-b");
      Check
        (Mark_Of (B, Here => "syn"),
         "A guess (something else contradicts it): ",
         "a private one of another topic");
      Check
        (Mark_Of (B, Here => "wd"), "A guess (it contradicts f-b): ",
         "at home it is named");
   end A_Contradiction;

   procedure Irreversible (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fragments.Fragment := A_Fragment ("a");

      procedure Expect (Wanted : String) is
         B : Base.Base;
      begin
         Learn (B, F);
         Check
           (Mark_Of (B, State => Before_Irreversible), Wanted, "irreversible");
      end Expect;
   begin
      --  Only what is sure gets another level.
      Expect ("Check first (can't be taken back): ");
      F.Guess := True;
      Expect ("A guess (from a dream): ");
      F := Of_Episode;
      Expect ("Check first (learned once; can't be taken back): ");
      F.Foreign := True;
      Expect
        ("Check first (others wrote it; learned once; can't be taken "
         & "back): ");
   end Irreversible;

   procedure A_Rule (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := Of_Episode;
   begin
      F.Version := +"hurl 6.1";
      Learn (B, F);
      Learn (B, A_Fragment ("b"));
      Pin (B, Warn);
      for State in Situation loop
         Check
           (Mark_Of (B, "hurl 7.0", State => State), "Take care: ",
            "no other reason counts");
      end loop;
      Pin (B, Ask);
      for State in Situation loop
         Check
           (Mark_Of (B, "hurl 7.0", State => State),
            "A rule, ask before you break it: ", "nor when it asks");
      end loop;
      Assert
        (Of_Fragment (B, B.Fragments ("f-a"), "", +"", Neither)
         = (Is_Rule => True, Severity => Ask, others => <>),
         "a rule and its severity");
      Oppose (B, "f-a", "f-b");
      Check
        (Mark_Of (B, State => Before_Irreversible),
         "A rule, ask before you break it (it contradicts f-b): ",
         "a contradiction is said");
      Pin (B, Warn);
      Check
        (Mark_Of (B), "Take care (it contradicts f-b): ", "with a warning");
      Apply (B, (Kind => Unpinned, Target => +"f-a", others => <>));
      Check
        (Mark_Of (B), "A guess (it contradicts f-b): ", "a level again");
      Apply (B, (Kind => Retired, Target => +"f-b", others => <>));
      Check (Mark_Of (B), "Check first (learned once): ", "as before");
   end A_Rule;

   procedure The_Version_In_A_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Text names no other version than Version, with the trigger Cue.
      procedure Fits (Version, Text : String; Cue : String := "curl") is
         B : Base.Base;
      begin
         Learn (B, A_Fragment ("a", Version => Version, Cue => Cue));
         Check (Mark_Of (B, Text), "", Version & " and " & Text);
      end Fits;

      --  Text names To in place of From.
      procedure Differs
        (Version, Text, From, To : String; Cue : String := "curl")
      is
         B : Base.Base;
      begin
         Learn (B, A_Fragment ("a", Version => Version, Cue => Cue));
         Check
           (Mark_Of (B, Text),
            "Check first (it holds for version " & From & ", not " & To
            & "): ",
            Version & " and " & Text);
      end Differs;
   begin
      Differs ("hurl 6.1", "run hurl 7.0 now", "6.1", "7.0");
      Differs ("Hurl v6.1", "HURL v7", "6.1", "7");
      Differs ("hurl 6", "hurl --version 7", "6", "7");
      Differs ("hurl 6", "hurl version 7", "6", "7");
      Differs ("hurl 6", "hurl -version 7", "6", "7");
      Differs ("hurl 6", "hurl -v 7", "6", "7");
      Differs ("hurl 6.1", "npm i hurl@7.0.2-rc1", "6.1", "7.0.2");
      Differs ("@orange/hurl 6.1", "npm i @orange/hurl@v7", "6.1", "7");
      Differs ("hurl 6.1", "hurl 6.10", "6.1", "6.10");
      Differs ("hurl 6.1 secret words", "hurl 7.0", "6.1", "7.0");
      Fits ("hurl 6.1", "hurl 6.1.357");
      Fits ("hurl 6.1.357", "hurl 6.1");
      Fits ("hurl 6.1", "from hurl 5.0 to hurl 6.1");
      Fits ("hurl 5.0 6.1", "hurl 6.1");
      Fits ("hurl 6.1", "hurl 3 times");
      Fits ("hurl 6.1", "hurl@3");
      Fits ("hurl 6.1", "helm 7.0");
      Fits ("hurl 6.1", "helm --version 7.0");
      Fits ("hurl 6.1", "helm@7.0");
      Fits ("hurl 6.1", "version 7.0");
      Fits ("hurl 6.1", "hurl 7..0");
      Fits ("hurl 6.1", "hurl 7.0.123456789012345678");
      Fits ("hurl 6.1", "");
      Fits ("hurl of today", "hurl 7.0");

      --  Without a name in it, those of the triggers count.
      Differs ("6.1", "hurl 7.0", "6.1", "7.0", Cue => "run hurl");
      Differs ("version 6.1", "hurl 7.0", "6.1", "7.0", Cue => "hurl");
      Fits ("6.1", "helm 7.0", Cue => "hurl");
      Fits ("6.1", "helm --version 7.0", Cue => "hurl --version");
      Fits ("hurl 6.1", "curl 7.0", Cue => "curl");
   end The_Version_In_A_Text;

   procedure Every_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Experiences;

      procedure Expect
        (Kind    : Experience_Kind;
         Why     : String;
         Topic   : String := "wd";
         Foreign : Boolean := False)
      is
         E : Experience;
      begin
         E.Kind := Kind;
         E.What.Topic := +Topic;
         E.What.Foreign := Foreign;
         E.Changed := +Early;
         Check
           (Mark (Of_Experience (E, Neither)), "Check first (" & Why & "): ",
            "looked up first");
         Check
           (Mark (Of_Experience (E, After_Error)),
            "Check first (" & Why & "): ", "also after an error");
         Check
           (Mark (Of_Experience (E, Before_Irreversible)),
            "Check first (" & Why & "; can't be taken back): ",
            "the same level there");
      end Expect;
   begin
      Expect (Happened, "a memory of 2026-12-23");
      Expect (Small, "a memory of 2026-12-23");
      Expect (Open_Point, "an open point of 2026-12-23");
      Expect (Closed_Point, "a closed point of 2026-12-23");
      Expect (Stand, "where wd stood on 2026-12-23");
      Expect (Stand, "where things stood on 2026-12-23", Topic => "");
      Expect
        (Happened, "a memory of 2026-12-23; others wrote it",
         Foreign => True);
   end Every_Experience;

   procedure The_Marks (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check (Mark ((others => <>)), "", "sure");
      Check
        (Mark ((Level => Check_First, Why => +"a; b", others => <>)),
         "Check first (a; b): ", "check first");
      Check
        (Mark ((Level => Guess, Why => +"a", others => <>)),
         "A guess (a): ", "a guess");
   end The_Marks;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Certainties");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Each_Reason_Alone'Access, "Each reason alone");
      Register_Routine (T, Use_Makes_Sure'Access, "Use makes sure");
      Register_Routine (T, A_Changed_Note'Access, "A changed note");
      Register_Routine (T, A_Contradiction'Access, "A contradiction");
      Register_Routine
        (T, Irreversible'Access, "Before something hard to undo");
      Register_Routine (T, A_Rule'Access, "A pinned fragment is a rule");
      Register_Routine
        (T, The_Version_In_A_Text'Access, "The version in a text");
      Register_Routine (T, Every_Experience'Access, "Every experience");
      Register_Routine (T, The_Marks'Access, "The marks");
   end Register_Tests;

end Synapse.Brain.Certainties.Tests;
