with AUnit.Assertions;

package body Synapse.Brain.Base.Tests is

   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type Fragments.Trigger;
   use all type Entries.Entry_Kind;
   use all type Adapters.Brain_Settings.Eviction;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Note : constant String := "notes/a.md";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  Applies E as the next entry of the record.
   procedure Next
     (B    : in out Base;
      E    : Entries.Item;
      Size : Positive := 200;
      How  : Adapters.Brain_Settings.Eviction := Oldest) is
   begin
      Apply
        (B, E, B.Ordinal + 1, (Size => Size, Evict => How, others => <>));
   end Next;

   --  An entry of the kind. Of the last three, it gets those its kind has.
   procedure Next
     (B       : in out Base;
      Kind    : Entries.Entry_Kind;
      Target  : String := "";
      Episode : String := "s1";
      Trigger : String := "";
      Other   : String := "")
   is
      E : Entries.Item (Kind);
   begin
      E.Episode := +Episode;
      if Kind in Fired | Trigger_Dropped then
         E.Trigger_Id := +Trigger;
      elsif Kind in Note_Changed | Retired | Entries.Contradiction then
         E.Other := +Other;
      end if;
      if Kind /= Episode_Began then
         E.Target := +Target;
      end if;
      Next (B, E);
   end Next;

   function A_Trigger (Id, Term : String) return Fragments.Trigger is
   begin
      return T : Fragments.Trigger do
         T.Id := +Id;
         T.Terms.Append (+Term);
      end return;
   end A_Trigger;

   --  The fragment f-Name with the trigger t-Name on the word Name.
   function A_Fragment
     (Name    : String;
      Source  : String := Note;
      Topic   : String := "";
      Text    : String := "text") return Fragments.Fragment is
   begin
      return F : Fragments.Fragment do
         F.Id      := +("f-" & Name);
         F.Text    := +Text;
         F.Source  := +Source;
         F.Topic   := +Topic;
         F.Triggers.Append (A_Trigger ("t-" & Name, Name));
      end return;
   end A_Fragment;

   procedure Make
     (B       : in out Base;
      F       : Fragments.Fragment;
      Episode : String := "s1";
      Size    : Positive := 200;
      How     : Adapters.Brain_Settings.Eviction := Oldest) is
   begin
      Next
        (B,
         (Kind    => Fragment_Made,
          Episode => +Episode,
          Made    => F,
          others  => <>),
         Size, How);
   end Make;

   --  Where the fragment stands in the list, 0 when nowhere.
   function Place_Of (B : Base; Id : String) return Natural is
     (Lists.Position (B.List, Id));

   procedure Fired_Counts_And_Shows (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Next (B, Fired, "f-a", "s2", "t-a");
      Next (B, Fired, "f-a", "s3", "t-a");
      Assert (B.Counts ("t-a") = (Fired => 2, Helped => 0), "two firings");
      Assert (B.Episodes ("s2").Shown.Contains ("f-a"), "shown");
      Assert (not B.Episodes.Contains ("s1"), "s1 was shown nothing");
      Assert (Place_Of (B, "f-a") = 1, "still in the list");

      Next (B, Fired, "f-a", "s2", "t-gone");
      Assert (not B.Counts.Contains ("t-gone"), "an unknown trigger");
      Next (B, Fired, Note, "s2");
      Assert (B.Episodes ("s2").Shown.Contains (Note), "a pointer");
      Assert (B.Counts.Length = 1, "a pointer has no trigger");
      Next (B, Fired, "f-a", "", "t-a");
      Assert (B.Counts ("t-a").Fired = 3, "without an episode");
      Assert (not B.Episodes.Contains (""), "no episode");
   end Fired_Counts_And_Shows;

   procedure Used_Moves_And_Helps (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Make (B, A_Fragment ("b"));
      Assert (Place_Of (B, "f-a") = 2, "before");
      Next (B, Used, "f-a", "s2");
      Assert (Place_Of (B, "f-a") = 1, "moved");
      Assert (not B.Counts.Contains ("t-a"), "no trigger showed it");

      Next (B, Fired, "f-a", "s2", "t-a");
      Next (B, Used, "f-a", "s3");
      Assert (B.Counts ("t-a").Helped = 0, "shown to another episode");
      Next (B, Used, "f-a", "s2");
      Assert (B.Counts ("t-a") = (1, 1), "helped");
      Next (B, Used, "f-a", "s2");
      Assert (B.Counts ("t-a") = (1, 1), "once for each firing");
      Assert (not B.Episodes.Contains ("s3"), "a use alone keeps no episode");
      Next (B, Used, "f-none", "s2");
   end Used_Moves_And_Helps;

   procedure A_Used_Locator (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Make (B, A_Fragment ("b", Topic => "wd"));
      Make (B, A_Fragment ("c", Source => "notes/c.md"));
      Make (B, A_Fragment ("d", Source => "notes/c.md", Topic => "wd"));
      Next (B, Fired, "f-a", "s2", "t-a");
      Next (B, Fired, "f-c", "s2", "t-c");
      Next (B, Used, Note, "s2");
      Assert (Place_Of (B, "f-b") = 1, "b moved, whatever its topic");
      Assert (Place_Of (B, "f-a") = 2, "a moved");
      Assert (B.Counts ("t-a").Helped = 1, "a helped");
      Assert (B.Counts ("t-c").Helped = 0, "c has another source");
   end A_Used_Locator;

   procedure Episodes_Start_And_Clear (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B       : Base;
      Started : Entries.Item :=
        (Kind       => Episode_Began,
         Episode    => +"s2",
         Trace => +"/tmp/s2.jsonl",
         others     => <>);
   begin
      Make (B, A_Fragment ("a"));
      Next (B, Started);
      Next (B, Fired, "f-a", "s2", "t-a");
      Next (B, Stopped, "f-b", "s2");
      Assert (B.Episodes ("s2").Shown.Contains ("f-b"), "shown by the stop");
      Next (B, (Replayed, Episode => +"s2", Count => 7, others => <>));

      Started.Trace := Null_Unbounded_String;
      Next (B, Started);
      Assert (B.Episodes ("s2").Shown.Length = 2, "resumed");
      Started.Cleared := True;
      Next (B, Started);
      Assert (B.Episodes ("s2").Shown.Is_Empty, "nothing is shown any more");
      Assert (B.Episodes ("s2").Stopped.Contains ("f-b"), "still stopped");
      Assert (B.Episodes ("s2").Trace = "/tmp/s2.jsonl", "trace");
      Assert (B.Episodes ("s2").Replayed = 7, "replayed turns");
      Next (B, Used, "f-a", "s2");
      Assert (B.Counts ("t-a").Helped = 1, "helped across the clear");
   end Episodes_Start_And_Clear;

   procedure The_Newest_Episodes_Stay (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Next (B, Episode_Began, Episode => "long");
      Next (B, Episode_Began, Episode => "quiet");
      Next (B, Fired, Note, "long");
      for N in 1 .. Max_Episodes - 1 loop
         Next (B, Episode_Began, Episode => "s" & N'Image);
      end loop;
      Assert (Natural (B.Episodes.Length) = Max_Episodes, "full");
      Assert (B.Episodes.Contains ("long"), "seen at work later");
      Assert (not B.Episodes.Contains ("quiet"), "quiet the longest");
      Next (B, (Replayed, Episode => +"quiet", Count => 1, others => <>));
      Assert (not B.Episodes.Contains ("quiet"), "a replay is no work");
   end The_Newest_Episodes_Stay;

   procedure Pushed_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Next (B, Fired, "f-a", "s1", "t-a");
      Make (B, A_Fragment ("b", Source => "episode claude:s1"));
      Make
        (B, A_Fragment ("d", Source => "notes/d.md", Topic => "wd"),
         Size => 2);
      Assert (not B.Fragments.Contains ("f-a"), "one list for all topics");
      Assert (B.Left.Length = 1, "one trigger is left over");
      Assert
        (B.Left (1) = (A_Trigger ("t-a", "a"), +Note, +""), "it is a's");
      Assert (B.Counts ("t-a").Fired = 1, "it keeps its counts");
      Next (B, Fired, Note, "s2", "t-a");
      Next (B, Used, Note, "s2");
      Assert (B.Counts ("t-a") = (2, 1), "and goes on counting");

      Make (B, A_Fragment ("e"), Size => 2);
      Assert (not B.Fragments.Contains ("f-b"), "b is gone");
      Assert (B.Left.Length = 1, "an episode is nothing to point to");

      Make (B, A_Fragment ("a"));
      Assert (B.Left.Is_Empty, "a is back");
      Assert (B.Counts ("t-a") = (2, 1), "with its counts");

      --  A size that became smaller.
      Make (B, A_Fragment ("g"), Size => 1);
      Assert (B.Left.Length = 3, "a, d and e");
      Assert (B.Left (1).Trigger.Id = "t-a", "the last one out first");
      Assert (B.Fragments.Contains ("f-g"), "the newest one stays");
      Assert (B.Fragments.Length = 1, "and nothing else");

      for N in 1 .. Max_Leftovers + 1 loop
         Make (B, A_Fragment ("x" & N'Image), Size => 1);
      end loop;
      Assert (Natural (B.Left.Length) = Max_Leftovers, "at most so many");
      Assert (not B.Counts.Contains ("t-a"), "the counts go too");
   end Pushed_Out;

   procedure A_New_Version (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
      F : Fragments.Fragment := A_Fragment ("a");
   begin
      F.Triggers.Append (A_Trigger ("t-old", "old"));
      Make (B, F);
      Make (B, A_Fragment ("b"));
      Next (B, Fired, "f-a", "s1", "t-a");
      Next (B, Fired, "f-a", "s1", "t-old");
      Next (B, Entries.Contradiction, "f-a", Other => "f-b");

      F.Triggers.Delete_Last;
      Make (B, F, "s2");
      Assert (B.Open.Length = 1, "the text is the same");
      F.Text := +"better";
      Make (B, F, "s2");
      Assert (Place_Of (B, "f-a") = 2, "keeps its place");
      Assert (B.Fragments ("f-a").Text = "better", "the new text");
      Assert (B.Counts.Contains ("t-a"), "a trigger that stayed");
      Assert (not B.Counts.Contains ("t-old"), "a trigger that went");
      Assert (B.Open.Is_Empty, "another text is another statement");

      F.Topic := +"wd";
      Make (B, F);
      Assert (Place_Of (B, "f-a") = 2, "also with another topic");

      F.Id := +"";
      Make (B, F);
      Assert (B.Fragments.Length = 2, "one without an id");
   end A_New_Version;

   procedure The_Same_Record_The_Same_Base (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Built return Base is
      begin
         return B : Base do
            for N in 1 .. 60 loop
               Make (B, A_Fragment ("x" & N'Image), Size => 7, How => Random);
            end loop;
         end return;
      end Built;

      First : constant Base := Built;
   begin
      Assert (First = Built, "twice the same");
      Assert (First.Ordinal = 60, "the last ordinal");
      Assert (First.Fragments.Length = 7, "the size");
      Assert
        ((for some N in 1 .. 53 =>
            First.Fragments.Contains ("f-x" & N'Image)),
         "not simply the oldest went");
   end The_Same_Record_The_Same_Base;

   procedure Pins (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Next (B, Pinned, "f-a");
      Next (B, Pinned, "f-none");
      Assert (B.Pins.Length = 1, "one pin");
      Assert (Place_Of (B, "f-a") = 0, "in no list");
      Make (B, A_Fragment ("b"), Size => 1);
      Make (B, A_Fragment ("c"), Size => 1);
      Make (B, A_Fragment ("a", Text => "new"), Size => 1);
      Next (B, Used, "f-a", "s2");
      Assert (B.Fragments ("f-a").Text = "new", "never pushed out");
      Assert (Place_Of (B, "f-a") = 0, "still in no list");
      Next (B, Unpinned, "f-a");
      Next (B, Unpinned, "f-c");
      Assert (B.Pins.Is_Empty, "no pin");
      Assert (Place_Of (B, "f-a") = 1, "at the head of its list");
   end Pins;

   procedure The_Severity_Of_A_Pin (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B, Before : Base;

      procedure Pin (How : Severity) is
      begin
         Next
           (B,
            (Kind     => Pinned,
             Target   => +"f-a",
             Severity => How,
             others   => <>));
      end Pin;
   begin
      Make (B, A_Fragment ("a"));
      Make (B, A_Fragment ("b"));
      Next (B, Pinned, "f-a");
      Assert (B.Pins ("f-a") = Warn, "a warning when nothing is said");
      Before := B;
      Pin (Ask);
      Assert (B.Pins ("f-a") = Ask, "pinned again with another one");
      Before.Pins ("f-a") := Ask;
      Before.Ordinal := B.Ordinal;
      Assert (B = Before, "nothing else changes");
      Make (B, A_Fragment ("a", Text => "new"));
      Assert (B.Pins ("f-a") = Ask, "it stays with a new text");
      Next (B, Unpinned, "f-a");
      Assert (B.Pins.Is_Empty, "unpinned");
      Pin (Warn);
      Assert (B.Pins ("f-a") = Warn, "pinned anew");
   end The_Severity_Of_A_Pin;

   Early : constant String := "2026-12-23T09:00:00+01:00";
   Late  : constant String := "2026-12-24T09:00:00+01:00";

   --  Makes F at the given time.
   procedure Make_At
     (B       : in out Base;
      F       : Fragments.Fragment;
      At_Time : String;
      Size    : Positive := 200) is
   begin
      Next
        (B,
         (Kind    => Fragment_Made,
          At_Time => +At_Time,
          Origin  => +"claude",
          Episode => +"s1",
          Made    => F,
          others  => <>),
         Size);
   end Make_At;

   --  The episode of the origin claude uses Target.
   procedure Use_It (B : in out Base; Target, Episode : String) is
   begin
      Next
        (B,
         (Kind    => Used,
          Origin  => +"claude",
          Episode => +Episode,
          Target  => +Target,
          others  => <>));
   end Use_It;

   procedure The_Time_It_Was_Made (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make_At (B, A_Fragment ("a"), Early);
      Assert (B.Pasts ("f-a").Made = Early, "the time of the entry");
      Assert (B.Pasts ("f-a").Users.Is_Empty, "nobody used it");
      Use_It (B, "f-a", "s2");
      Make_At (B, A_Fragment ("a"), Late);
      Assert (B.Pasts ("f-a").Made = Late, "the same text again");
      Assert (B.Pasts ("f-a").Users.Length = 1, "its users stay");
      Make_At (B, A_Fragment ("a", Text => "other"), Late);
      Assert (B.Pasts ("f-a").Users.Is_Empty, "another text has no users");
      Assert (B.Pasts ("f-a").Made = Late, "but a time");
   end The_Time_It_Was_Made;

   procedure Who_Used_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make_At (B, A_Fragment ("a"), Early);
      Make_At (B, A_Fragment ("b"), Early);
      Make_At (B, A_Fragment ("c", Source => "notes/c.md"), Early);
      Next (B, Pinned, "f-b");
      Use_It (B, "f-a", "s2");
      Use_It (B, "f-a", "s2");
      Assert (B.Pasts ("f-a").Users.Length = 1, "one episode counts once");
      Assert
        (B.Pasts ("f-a").Users.Contains ("episode claude:s2"),
         "as in a source");
      Use_It (B, "f-a", "");
      Assert (B.Pasts ("f-a").Users.Length = 1, "no episode");
      Use_It (B, Note, "s3");
      Assert (B.Pasts ("f-a").Users.Length = 2, "a use of the source");
      Assert (B.Pasts ("f-b").Users.Length = 1, "also for a pinned one");
      Assert (B.Pasts ("f-c").Users.Is_Empty, "not for another source");
      Use_It (B, "f-b", "s4");
      Assert (B.Pasts ("f-b").Users.Length = 2, "a pinned one itself");
      Use_It (B, "f-a", "s4");
      Use_It (B, "f-a", "s5");
      Assert
        (Natural (B.Pasts ("f-a").Users.Length) = Most_Users,
         "at most so many");
   end Who_Used_It;

   procedure No_Past_Without_Its_Fragment (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make_At (B, A_Fragment ("a"), Early);
      Next (B, Retired, "f-a");
      Assert (B.Pasts.Is_Empty, "retired");
      Make_At (B, A_Fragment ("b"), Early);
      Make_At (B, A_Fragment ("c"), Early, Size => 1);
      Assert (not B.Pasts.Contains ("f-b"), "pushed out");
      Assert (B.Pasts.Length = 1, "the other one has its past");
   end No_Past_Without_Its_Fragment;

   procedure The_Time_Of_A_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      New_Note : constant String := "notes/new.md";
      B        : Base;

      procedure Change (At_Time : String; Other : String := "") is
      begin
         Next
           (B,
            (Kind    => Note_Changed,
             At_Time => +At_Time,
             Target  => +Note,
             Other   => +Other,
             others  => <>));
      end Change;
   begin
      Change (Late);
      Assert (B.Items.Is_Empty, "an unknown note");
      B.Items.Insert
        (Note, (Locator => +Note, Changed => +Early, others => <>));
      Change ("");
      Assert (B.Items (Note).Changed = Early, "without a time");
      Change (Late);
      Assert (B.Items (Note).Changed = Late, "changed");
      Change ("2026-12-25T09:00:00+01:00", Other => New_Note);
      Assert (B.Items (New_Note).Changed = Late, "only renamed");
   end The_Time_Of_A_Note;

   procedure Retired_And_Contradicted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
   begin
      Make (B, A_Fragment ("a"));
      Make (B, A_Fragment ("b"));
      Next (B, Fired, "f-a", "s1", "t-a");
      Next (B, Entries.Contradiction, "f-a", Other => "f-b");
      Next (B, Entries.Contradiction, "f-b", Other => "f-a");
      Next (B, Entries.Contradiction, "f-a", Other => "f-none");
      Assert (B.Open.Length = 1, "each pair once");
      Next (B, Pinned, "f-a");
      Next (B, Retired, "f-a", Other => "f-b");
      Next (B, Retired, "f-none");
      Assert (not B.Fragments.Contains ("f-a"), "gone");
      Assert (B.Pins.Is_Empty, "no longer pinned");
      Assert (B.Open.Is_Empty, "decided");
      Assert (B.Counts.Is_Empty, "no counts");
      Assert (B.Left.Is_Empty, "nothing points to what is not true");
      Assert (Place_Of (B, "f-b") = 1, "the other one");
   end Retired_And_Contradicted;

   procedure Triggers_Change (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;

      procedure Set (Id, Term : String; Target : String := "f-a") is
      begin
         Next
           (B,
            (Kind        => Trigger_Set,
             Target      => +Target,
             New_Trigger => A_Trigger (Id, Term),
             others      => <>));
      end Set;
   begin
      Make (B, A_Fragment ("a"));
      Set ("t-n", "new");
      Set ("t-a", "narrow");
      Set ("t-z", "zero", "f-none");
      Assert (B.Fragments ("f-a").Triggers.Length = 2, "two triggers");
      Assert
        (B.Fragments ("f-a").Triggers (1) = A_Trigger ("t-a", "narrow"),
         "one replaced");
      Assert (Holders (B, "narrow").Length = 1, "in the table");
      Assert (Holders (B, "zero").Is_Empty, "no such fragment");
      Next (B, Fired, "f-a", "s1", "t-n");
      Next (B, Trigger_Dropped, "f-a", Trigger => "t-n");
      Assert (B.Fragments ("f-a").Triggers.Length = 1, "one dropped");
      Assert (B.Counts.Is_Empty, "with its counts");

      Make (B, A_Fragment ("b"), Size => 1);
      Assert (B.Left.Length = 1, "left over");
      Next (B, Trigger_Dropped, "f-a", Trigger => "t-a");
      Assert (B.Left.Is_Empty, "a leftover dropped");
   end Triggers_Change;

   procedure A_Renamed_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      New_Note : constant String := "notes/new.md";
      B        : Base;
      P        : Pointer;
   begin
      Make (B, A_Fragment ("a"));
      Make (B, A_Fragment ("b"), Size => 1);
      P.Items.Append (+"notes/z.md");
      P.Items.Append (+Note);
      B.Pointers.Append (P);
      B.Items.Insert
        (Note, (Title => +"A", Locator => +Note, others => <>));
      Next (B, Note_Changed, Note);
      Assert (B.Fragments ("f-b").Source = Note, "only changed");
      Next (B, Note_Changed, Note, Other => New_Note);
      Assert (B.Fragments ("f-b").Source = New_Note, "a fragment");
      Assert (B.Left (1).Locator = New_Note, "a leftover");
      Assert (B.Pointers (1).Items (1) = "notes/z.md", "another note");
      Assert (B.Pointers (1).Items (2) = New_Note, "a pointer");
      Assert (not B.Items.Contains (Note), "the old item");
      Assert (B.Items (New_Note).Locator = New_Note, "the item");
      Assert (B.Items (New_Note).Title = "A", "its title");
   end A_Renamed_Note;

   procedure Gaps_And_Sleep (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;

      procedure Miss (Query : String) is
      begin
         Next (B, (Kind => Gap, Query => +Query, others => <>));
      end Miss;
   begin
      Miss ("one");
      Miss ("two");
      Miss ("one");
      Miss ("");
      Next (B, (Kind => Searched, Query => +"three", others => <>));
      Assert (B.Gaps.Length = 2, "each once");
      Assert (B.Gaps (1) = "one", "the newest first");
      for N in 1 .. Max_Gaps loop
         Miss (N'Image);
      end loop;
      Assert (Natural (B.Gaps.Length) = Max_Gaps, "at most so many");
      Assert (not B.Gaps.Contains (+"one"), "the oldest went");

      Next
        (B,
         (Kind    => Slept,
          Origin  => +"codex",
          At_Time => +"2026-12-23T09:00:00+01:00",
          others  => <>));
      Assert (B.Last_Sleep ("codex") = "2026-12-23", "the date");
      Assert (not B.Last_Sleep.Contains ("claude"), "of one origin");
   end Gaps_And_Sleep;

   procedure The_Table_Of_Words (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;
      F : Fragments.Fragment := A_Fragment ("a");
      P : Pointer;

      --  What holds Word is the one Of_What.
      procedure Check (Word : String; Of_What : Holder) is
         Found : constant Holder_Sets.Set := Holders (B, Word);
      begin
         Assert (Found.Length = 1, Word & " has" & Found.Length'Image);
         Assert (Found.First_Element = Of_What, Word & " has another one");
      end Check;
   begin
      F.Triggers (1).Terms.Append (+"Git push");
      Make (B, F);
      Check ("push", (Of_Fragment, +"f-a", 0));
      Check ("git", (Of_Fragment, +"f-a", 0));
      Assert (Holders (B, "pus").Is_Empty, "a part of a word");

      P.Terms.Append (+"TKT-73");
      B.Pointers.Append (P);
      Compile (B);
      Check ("tkt-73", (Of_Pointer, +"", 1));

      Make (B, A_Fragment ("b"), Size => 1);
      Assert (Holders (B, "push").Contains ((Of_Leftover, +"t-a", 0)),
              "left over");
      Compile (B);
      Check ("push", (Of_Leftover, +"t-a", 0));
      Next (B, Retired, "f-b");
      Compile (B);
      Assert (Holders (B, "b").Is_Empty, "gone");
   end The_Table_Of_Words;

   --  The experience e-Name with the trigger t-Name on the word Name.
   function An_Experience (Name : String) return Experiences.Experience is
   begin
      return E : Experiences.Experience do
         E.What    := A_Fragment (Name, Source => "episode claude:s1");
         E.What.Id := +("e-" & Name);
      end return;
   end An_Experience;

   procedure Acts_Are_Counted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base;

      procedure Use_It (Target, Episode : String) is
      begin
         Next
           (B,
            (Kind    => Used,
             At_Time => +"2026-12-23T09:00:00+01:00",
             Origin  => +"codex",
             Episode => +Episode,
             Target  => +Target,
             others  => <>));
      end Use_It;
   begin
      Make (B, A_Fragment ("a"));
      Use_It ("e-a", "s2");
      Use_It ("e-a", "s3");
      Use_It ("e-a", "");
      Use_It ("f-a", "s2");
      Use_It (Note, "s2");
      Next (B, Remembered, "e-b", "s2");
      Assert (B.Acts.Length = 1, "only of the experience that was used");
      Assert (B.Acts ("e-a").Length = 2, "only with an episode");
      Assert
        (Experiences."="
           (B.Acts ("e-a") (1),
            (Episode => +"episode codex:s2",
             At_Time => +"2026-12-23T09:00:00+01:00")),
         "the episode as in a source, and the time");
      Assert (B.Ordinal = 7, "every entry is counted");
   end Acts_Are_Counted;

   procedure Experiences_In_The_Base (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B     : Base;
      Items : Experiences.Experience_Vectors.Vector;

      function Is_Held (Id, Word : String) return Boolean is
        (Holders (B, Word).Contains ((Of_Experience, +Id, 0)));
   begin
      Make (B, A_Fragment ("a"), Size => 1);
      Items.Append (An_Experience ("a"));
      Items.Append (An_Experience ("b"));
      Set_Experiences (B, Items);
      Assert (Is_Held ("e-a", "a") and then Is_Held ("e-b", "b"), "held");
      Assert (Holders (B, "a").Contains ((Of_Fragment, +"f-a", 0)),
              "beside the fact with the same word");
      Compile (B);
      Assert (Is_Held ("e-b", "b"), "held after compiling");

      Assert (Has (B, Layers.Experience, "e-a"), "in its layer");
      Assert (not Has (B, Layers.Facts, "e-a"), "not in that of the facts");
      Assert (not Has (B, Layers.Experience, "f-a"), "nor the other way");
      Assert (Get (B, Layers.Experience, "e-b").Id = "e-b", "is given");

      Assert (B.Fragments.Length = 1, "no fact is added or pushed out");
      Assert (Place_Of (B, "e-a") = 0, "in no list");
      Assert (Lists.Places (B.List).Length = 1, "the list as before");

      Items.Delete_First;
      Set_Experiences (B, Items);
      Assert (not Has (B, Layers.Experience, "e-a"), "one that is gone");
      Assert (Has (B, Layers.Experience, "e-b"), "one that stayed");
      Compile (B);
      Assert (not Is_Held ("e-a", "a"), "its word is gone too");
   end Experiences_In_The_Base;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Base");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Fired_Counts_And_Shows'Access, "Fired counts and shows");
      Register_Routine
        (T, Used_Moves_And_Helps'Access, "Used moves and helps");
      Register_Routine
        (T, A_Used_Locator'Access,
         "A used locator counts for its fragments");
      Register_Routine
        (T, Episodes_Start_And_Clear'Access, "Episodes start and clear");
      Register_Routine
        (T, The_Newest_Episodes_Stay'Access, "The newest episodes stay");
      Register_Routine
        (T, Pushed_Out'Access, "A fragment pushed out leaves its triggers");
      Register_Routine
        (T, A_New_Version'Access, "A new version keeps its place");
      Register_Routine
        (T, The_Same_Record_The_Same_Base'Access,
         "The same record gives the same base");
      Register_Routine (T, Pins'Access, "Pinned and unpinned");
      Register_Routine
        (T, The_Severity_Of_A_Pin'Access, "The severity of a pin");
      Register_Routine
        (T, The_Time_It_Was_Made'Access, "The time a fragment was made");
      Register_Routine
        (T, Who_Used_It'Access, "The episodes that used a fragment");
      Register_Routine
        (T, No_Past_Without_Its_Fragment'Access,
         "No past without its fragment");
      Register_Routine (T, The_Time_Of_A_Note'Access, "The time of a note");
      Register_Routine
        (T, Retired_And_Contradicted'Access, "Retired and contradicted");
      Register_Routine (T, Triggers_Change'Access, "Triggers change");
      Register_Routine (T, A_Renamed_Note'Access, "A renamed note");
      Register_Routine (T, Gaps_And_Sleep'Access, "Gaps and sleep");
      Register_Routine (T, The_Table_Of_Words'Access, "The table of words");
      Register_Routine
        (T, Acts_Are_Counted'Access, "The uses of an experience are counted");
      Register_Routine
        (T, Experiences_In_The_Base'Access,
         "Experiences take no place from the facts");
   end Register_Tests;

end Synapse.Brain.Base.Tests;
