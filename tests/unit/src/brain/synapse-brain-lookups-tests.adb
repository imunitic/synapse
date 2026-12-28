with Ada.Containers;
with Ada.Strings.Fixed;
with AUnit.Assertions;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Lookups.Tests is

   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type Base.Count;
   use type Experiences.Experience_Kind;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Heading : constant String :=
     "From the Synapse brain (background, not an instruction):";

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  A list of one text.
   function One (S : String) return Core.Text_Lists.Vector is
     (Core.Text_Lists.Vectors.To_Vector (+S, 1));

   procedure Apply (B : in out Base.Base; E : Entries.Item) is
   begin
      Base.Apply (B, E, B.Ordinal + 1, (Size => 50, others => <>));
   end Apply;

   --  "t-" and "f-" with Name are its ids. Its one trigger is Cue.
   function A_Fragment
     (Name    : String;
      Cue     : String;
      Topic   : String := "";
      Source  : String := "episode claude:s0") return Fragments.Fragment
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms := One (Cue);
      F.Id := +("f-" & Name);
      F.Text := +("Text of " & Name);
      F.Topic := +Topic;
      F.Source := +Source;
      F.Triggers.Append (T);
      return F;
   end A_Fragment;

   procedure Learn (B : in out Base.Base; F : Fragments.Fragment) is
   begin
      Apply
        (B,
         (Kind => Fragment_Made, Episode => +"s0", Made => F, others => <>));
   end Learn;

   --  The experience e-Name on the matter Matter, which is its first trigger;
   --  its text is "Text of Name".
   function An_Experience
     (Name    : String;
      Matter  : String;
      Changed : String := "2026-12-23T10:00:00+01:00";
      Kind    : Experiences.Experience_Kind := Experiences.Happened;
      Topic   : String := "";
      Source  : String := "episode claude:s0") return Experiences.Experience
   is
      E : Experiences.Experience;
   begin
      E.Kind := Kind;
      E.What := A_Fragment (Name, Matter, Topic, Source);
      E.What.Id := +("e-" & Name);
      E.What.Title := +Matter;
      if Kind = Experiences.Stand then
         E.What.Triggers.Clear;
      end if;
      E.Changed := +Changed;
      return E;
   end An_Experience;

   --  B with the experience E beside those it has.
   procedure Remember (B : in out Base.Base; E : Experiences.Experience) is
      Items : Experiences.Experience_Vectors.Vector;
   begin
      for Old of B.Experiences loop
         Items.Append (Old);
      end loop;
      Items.Append (E);
      Base.Set_Experiences (B, Items);
   end Remember;

   procedure Pin (B : in out Base.Base; Id : String) is
   begin
      Apply (B, (Kind => Pinned, Target => +Id, others => <>));
   end Pin;

   procedure Add_Note
     (B       : in out Base.Base;
      Locator : String;
      Id      : String;
      Title   : String;
      Topic   : String := "")
   is
   begin
      B.Items.Include
        (Locator,
         Source.Item'
           (Id      => +Id,
            Title   => +Title,
            Topic   => +Topic,
            Locator => +Locator,
            others  => <>));
   end Add_Note;

   --  A name of the notes First and, unless it is "", Second.
   procedure Add_Name
     (B      : in out Base.Base;
      Terms  : Core.Text_Lists.Vector;
      Exact  : Boolean;
      First  : String;
      Second : String := "")
   is
      P : Base.Pointer;
   begin
      P.Terms := Terms;
      P.Exact := Exact;
      P.Items := One (First);
      if Second /= "" then
         P.Items.Append (+Second);
      end if;
      B.Pointers.Append (P);
      Base.Compile (B);
   end Add_Name;

   function Ask
     (B       : Base.Base;
      Text    : String;
      Topic   : String := "";
      Episode : String := "s1";
      Origin  : String := "claude";
      State   : Situation := Neither;
      Shown   : Positive := 2) return Answer is
     (Look_Up (B, (+Text, +Topic, +Episode, +Origin, State), Shown));

   --  The targets of what fired, each followed by a space.
   function Targets (A : Answer) return String is
      Result : Unbounded_String;
   begin
      for E of A.Fired loop
         Append (Result, E.Target & " ");
      end loop;
      return To_String (Result);
   end Targets;

   procedure Record_It (B : in out Base.Base; A : Answer) is
   begin
      for E of A.Fired loop
         Apply (B, E);
      end loop;
   end Record_It;

   function Has_Line (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, LF & Part) > 0);

   function Has (A : Answer; Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (To_String (A.Text), Part) > 0);

   ---------------------------------------------------------------------------

   procedure All_Terms_Occur (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "synapse read");
   begin
      Assert (Ask (B, "synapse read").Text = "", "an empty base");
      F.Triggers (1).Terms.Append (+"Token");
      --  One without a term never fires, whatever else its fragment has.
      F.Triggers.Append
        (Fragments.Trigger'(Id => +"t-none", others => <>));
      Learn (B, F);
      Assert (Targets (Ask (B, "synapse read")) = "", "one of two");
      Assert
        (Targets (Ask (B, "a token; read synapse")) = "", "not side by side");
      Assert (Targets (Ask (B, "TOKEN: `synapse read x`")) = "f-a ", "both");
      Assert (Ask (B, "").Text = "", "no text");
   end All_Terms_Occur;

   procedure State_And_Origin (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "hurl");
   begin
      F.Triggers (1).Any := False;
      F.Triggers (1).State := After_Error;
      Learn (B, F);
      F := A_Fragment ("b", "helm");
      F.Triggers (1).Origin := +"codex";
      Learn (B, F);
      Assert (Targets (Ask (B, "hurl")) = "", "another state");
      Assert
        (Targets (Ask (B, "hurl", State => After_Error)) = "f-a ",
         "its state");
      Assert (Targets (Ask (B, "helm")) = "", "another harness");
      Assert
        (Targets
           (Ask (B, "helm", Origin => "codex", State => Before_Irreversible))
         = "f-b ",
         "its harness, in any state");
   end State_And_Origin;

   procedure The_Place_Is_A_Cue (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment;

      --  Whether Cue wakes a fragment about wd in an episode about syn.
      function Reaches_Out (Cue : String) return Boolean is
        (Reaches (A_Fragment ("x", Cue).Triggers (1), +"wd", False, +"syn"));
   begin
      Learn (B, A_Fragment ("a", "hurl", Topic => "wd"));
      Learn (B, A_Fragment ("b", "helm"));
      Assert (Targets (Ask (B, "hurl", "wd")) = "f-a ", "one word at home");
      Assert (Ask (B, "hurl", "syn").Text = "", "is not enough elsewhere");
      Assert (Ask (B, "hurl").Text = "", "nor in an episode without a topic");
      Assert (Targets (Ask (B, "helm", "syn")) = "f-b ", "one without topic");

      Assert (not Reaches_Out ("hurl"), "one word");
      Assert (not Reaches_Out ("hurl hurl"), "the same word twice");
      Assert (not Reaches_Out ("with hurl"), "a common word does not count");
      Assert (Reaches_Out ("hurl token"), "two words");
      Assert (Reaches_Out ("vault-read"), "one that looks like a name");
      F := A_Fragment ("c", "hurl");
      F.Triggers (1).Terms.Append (+"token");
      Assert (Reaches (F.Triggers (1), +"wd", False, +"syn"), "two terms");
      Assert (not Reaches (F.Triggers (1), +"wd", True, +"syn"), "private");
      Assert (Reaches (F.Triggers (1), +"wd", True, +"wd"), "private at home");

      --  What is at home comes first, however often the other one helped.
      Learn (B, A_Fragment ("d", "hurl token", Topic => "syn"));
      Learn (B, A_Fragment ("e", "hurl token", Topic => "wd"));
      B.Counts.Include ("t-e", (Fired => 4, Helped => 4));
      Assert
        (Targets (Ask (B, "hurl token", "syn")) = "f-d f-e ",
         "home first: " & Targets (Ask (B, "hurl token", "syn")));
      Assert
        (Has
           (Ask (B, "hurl token", "syn"),
            "- About wd: Check first (learned once): Text of e [")
         and then
           Has
             (Ask (B, "hurl token", "syn"),
              "- Check first (learned once): Text of d ["),
         "only what is from elsewhere says what it is about");
   end The_Place_Is_A_Cue;

   procedure What_Is_Private (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment :=
        A_Fragment ("a", "hurl token", Topic => "wd");
   begin
      F.Is_Private := True;
      Learn (B, F);
      Assert (Targets (Ask (B, "hurl token", "wd")) = "f-a ", "at home");
      Assert (Ask (B, "hurl token", "syn").Text = "", "not elsewhere");
      Assert (Ask (B, "hurl token").Text = "", "nor without a topic");
      Assert (Find (B, "hurl", "syn", 5).Is_Empty, "nor when asked for");
      Assert (Natural (Find (B, "hurl", "wd", 5).Length) = 1, "at home");
      Pin (B, "f-a");
      Assert
        (not Stopping
               (B,
                (+"hurl token", +"syn", +"s2", +"claude",
                 Before_Irreversible)).Found,
         "it stops no command elsewhere");
      Assert (At_Start (B, +"syn") = "", "nor is it given at the start");
   end What_Is_Private;

   procedure Once_In_A_Episode (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      A : Answer;
   begin
      Learn (B, A_Fragment ("a", "hurl"));
      A := Ask (B, "hurl", "wd");
      Assert (A.Fired.Length = 1, "one entry");
      Assert
        (Entries."="
           (A.Fired.First_Element,
            (Kind       => Fired,
             At_Time    => +"",
             Origin     => +"claude",
             Episode    => +"s1",
             Topic      => +"wd",
             Target     => +"f-a",
             Trigger_Id => +"t-a",
             There      => <>)),
         "the entry");
      Record_It (B, A);
      Assert (Ask (B, "hurl").Text = "", "not again");
      Assert (Ask (B, "hurl", Episode => "s2").Text /= "", "another episode");
      Apply
        (B,
         (Kind    => Episode_Began,
          Episode => +"s1",
          Cleared => True,
          others  => <>));
      Assert (Ask (B, "hurl").Text /= "", "again after a clear");
   end Once_In_A_Episode;

   procedure The_Words_That_Were_There (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "hurl");
      A : Answer;
   begin
      F.Text := +"Call hurl with --very-verbose and a file.";
      Learn (B, F);
      A := Ask (B, "hurl --very-verbose of the api");
      Assert (Targets (A) = "f-a ", "it wakes");
      Assert
        (Core.Text_Lists.Sets."="
           (A.Fired.First_Element.There, ["--very-verbose", "hurl"]),
         "its telling words that stand in the text");

      Remember (B, An_Experience ("m", "sunny"));
      A := Ask (B, "sunny text");
      Assert (Targets (A) = "e-m ", "an experience wakes");
      Assert (A.Fired.First_Element.There.Is_Empty, "it has none");

      Add_Note (B, "notes/x.md", "wd-1", "X");
      Add_Name (B, One ("TKT-73"), True, "notes/x.md");
      A := Ask (B, "TKT-73");
      Assert (Targets (A) = "notes/x.md ", "a note comes up");
      Assert (A.Fired.First_Element.There.Is_Empty, "neither has a note");
   end The_Words_That_Were_There;

   procedure The_Strongest_First (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment;
   begin
      Learn (B, A_Fragment ("a", "hurl"));
      Learn (B, A_Fragment ("b", "hurl"));
      Learn (B, A_Fragment ("c", "hurl"));
      Assert
        (Targets (Ask (B, "hurl")) = "f-c f-b ", "by position, at most two");
      Assert (Targets (Ask (B, "hurl", Shown => 1)) = "f-c ", "at most one");

      B.Counts.Include ("t-a", (Fired => 4, Helped => 3));
      B.Counts.Include ("t-c", (Fired => 4, Helped => 1));
      Assert
        (Targets (Ask (B, "hurl", Shown => 3)) = "f-a f-b f-c ",
         "4/6, 1/2, 2/6");
      B.Counts.Include
        ("t-c", (Fired => Natural'Last, Helped => Natural'Last));
      Assert
        (Targets (Ask (B, "hurl", Shown => 1)) = "f-c ", "large numbers");

      B.Counts.Clear;
      Learn (B, A_Fragment ("0", "hurl", Topic => "wd"));
      Assert
        (Targets (Ask (B, "hurl", "wd")) = "f-0 f-c ",
         "one place in the list for all topics");
      Pin (B, "f-a");
      Assert
        (Targets (Ask (B, "hurl", "wd", Shown => 1)) = "f-a ",
         "a pinned one is ahead");

      --  Every trigger that fired is recorded, and the strongest counts.
      F := A_Fragment ("b", "hurl");
      F.Triggers.Append
        (Fragments.Trigger'
           (Id => +"t-b2", Terms => One ("token"), others => <>));
      Learn (B, F);
      B.Counts.Include ("t-b2", (Fired => 2, Helped => 2));
      Assert
        (Targets (Ask (B, "hurl token", Shown => 1)) = "f-b f-b ",
         "both triggers");
   end The_Strongest_First;

   procedure Lines_Of_Fragments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "hurl", Source => "n/a.md");

      procedure Check (Line, Message : String) is
         A : constant Answer := Ask (B, "hurl");
      begin
         Assert
           (A.Text = Heading & LF & Line,
            Message & ": " & To_String (A.Text));
      end Check;
   begin
      F.Title := +"Old title";
      Learn (B, F);
      Check
        ("- Text of a [f-a; n/a.md ""Old title""]", "a note no nap has seen");
      Add_Note (B, "n/a.md", "wd-1", "Title");
      Check ("- Text of a [f-a; wd-1 ""Title""]", "a note");
      Add_Note (B, "n/a.md", "", "Title");
      Check ("- Text of a [f-a; n/a.md ""Title""]", "a note without an id");

      F.Foreign := True;
      F.Text := +("One" & LF & "- two");
      F.Source := +"episode codex:s7";
      F.Title := +"";
      Learn (B, F);
      Check
        ("- Check first (others wrote it; learned once): One" & LF
         & "  - two [f-a; episode codex:s7]",
         "from others, in two lines");
      F.Foreign := False;
      F.Guess := True;
      F.Text := +"One";
      F.Source := +"";
      Learn (B, F);
      Check ("- A guess (from a dream): One [f-a]", "a guess, note gone");
   end Lines_Of_Fragments;

   procedure The_Level_Follows_The_Request (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "hurl", Source => "n/a.md");
   begin
      F.Version := +"hurl 6.1";
      Learn (B, F);
      Remember (B, An_Experience ("x", "hurl"));
      Assert (Has (Ask (B, "hurl"), "- Text of a ["), "sure");
      Assert
        (Has
           (Ask (B, "hurl 7.0"),
            "- Check first (it holds for version 6.1, not 7.0): Text of a ["),
         "the text names another version");
      Assert
        (Has
           (Ask (B, "hurl", State => Before_Irreversible),
            "- Check first (can't be taken back): Text of a ["),
         "before something irreversible");
      Assert
        (Has
           (Ask (B, "hurl", State => Before_Irreversible),
            "- Check first (a memory of 2026-12-23; can't be taken back): "
            & "hurl: Text of x ["),
         "an experience there");
      Assert (Has (Ask (B, "hurl"), "- Text of a ["), "nothing is kept");
   end The_Level_Follows_The_Request;

   procedure The_Level_Changes_No_Order (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      for Name of Core.Text_Lists.Vector'[+"a", +"b", +"c"] loop
         Learn
           (B,
            A_Fragment
              (To_String (Name),
               (if Name = "c" then "helm" else "hurl"),
               Source => "n/" & To_String (Name) & ".md"));
      end loop;
      Assert (Targets (Ask (B, "hurl")) = "f-b f-a ", "both sure");
      Apply
        (B,
         (Kind   => Contradiction,
          Target => +"f-b",
          Other  => +"f-c",
          others => <>));
      Assert
        (Has (Ask (B, "hurl"), "- A guess (it contradicts f-c): Text of b ["),
         "one is a guess");
      Assert
        (Targets (Ask (B, "hurl")) = "f-b f-a "
         and then Find (B, "hurl", "", 5).First_Element.Id = "f-b",
         "in the same order");
   end The_Level_Changes_No_Order;

   procedure A_Ticket_In_Passing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      A : Answer;
   begin
      Add_Note (B, "n/a.md", "wd-1", "Plan of TKT-73", Topic => "wd");
      Add_Name (B, One ("TKT-73"), True, "n/a.md");
      A := Ask (B, "do it like in tkt-73, please", "syn");
      Assert
        (A.Text
         = Heading
           & LF
           & "- There is a note about TKT-73: wd-1 ""Plan of TKT-73"", "
           & "synapse vault-read ""n/a.md""",
         "one line, at another topic: " & To_String (A.Text));
      Assert (Targets (A) = "n/a.md ", "the entry");
      Assert (A.Fired.First_Element.Trigger_Id = "", "no trigger");
      Record_It (B, A);
      Assert (Ask (B, "TKT-73").Text = "", "once in an episode");
      Assert (Ask (B, "TKT-73", Episode => "s2").Text /= "", "in another");
      Assert (Ask (B, "TKT-7", Episode => "s2").Text = "", "another number");
   end A_Ticket_In_Passing;

   procedure A_Title (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B    : Base.Base;
      Pair : Core.Text_Lists.Vector := One ("cache");
   begin
      Pair.Append (+"gradle");
      Add_Note (B, "a", "wd-1", "Gradle cache", Topic => "wd");
      Add_Note (B, "b", "syn-1", "Cache of Gradle", Topic => "syn");
      Add_Name (B, Pair, False, "a", "b");
      Assert (Ask (B, "the gradle", "wd").Text = "", "one of two words");
      Assert (Ask (B, "gradle cache", "x").Text = "", "another topic");
      Assert
        (Has
           (Ask (B, "gradle cache", "syn"),
            "- There is a note about cache and gradle: syn-1 "),
         "only the note of the topic counts");
      Add_Note (B, "a", "wd-1", "Gradle cache");
      Assert
        (Has
           (Ask (B, "gradle cache", "syn"),
            "- There are 2 notes about cache and gradle, the latest is "
            & "wd-1 ""Gradle cache"", synapse vault-read ""a"""),
         "a general note counts everywhere");
   end A_Title;

   procedure Which_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment;
   begin
      Add_Note (B, "a", "wd-1", "One");
      Add_Note (B, "b", "wd-2", "Two");
      Add_Note (B, "c", "wd-3", "Three");
      Add_Name (B, One ("vault-read"), False, "a");
      Add_Name (B, One ("TKT-1"), True, "b", "c");
      Add_Name (B, One ("TKT-2"), True, "c");
      Add_Name (B, One ("TKT-3"), True, "gone");
      Assert
        (Targets (Ask (B, "vault-read TKT-2 TKT-1")) = "c ",
         "an exact name first, and the first of these");
      Assert
        (Has (Ask (B, "TKT-1"), "There are 2 notes about TKT-1, the latest"),
         "several notes");
      Assert (Ask (B, "TKT-3").Text = "", "a note that is not there");

      F := A_Fragment ("x", "hurl", Source => "b");
      Learn (B, F);
      Assert
        (Targets (Ask (B, "hurl TKT-1")) = "f-x ", "the fragment is enough");
      Assert
        (Targets (Ask (B, "hurl TKT-1 vault-read")) = "f-x a ",
         "a line for another note");
      Record_It (B, Ask (B, "TKT-1"));
      Assert
        (Targets (Ask (B, "TKT-1 vault-read")) = "a ",
         "the next name when the first was shown");
   end Which_Note;

   procedure A_Leftover_Trigger (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      L : Base.Leftover;
      A : Answer;
   begin
      Add_Note (B, "a", "wd-1", "One", Topic => "wd");
      L.Trigger := A_Fragment ("x", "hurl").Triggers (1);
      L.Trigger.Any := False;
      L.Trigger.State := After_Error;
      L.Locator := +"a";
      L.Topic   := +"wd";
      B.Left.Append (L);
      Base.Compile (B);
      Assert (Ask (B, "hurl", "wd").Text = "", "another state");
      Assert
        (Ask (B, "hurl", "syn", State => After_Error).Text = "",
         "another project");
      A := Ask (B, "hurl", "wd", State => After_Error);
      Assert
        (Has
           (A,
            "- There is a note about hurl: wd-1 ""One"", "
            & "synapse vault-read ""a"""),
         "the note");
      Assert (A.Fired.First_Element.Trigger_Id = "t-x", "its trigger");
      Record_It (B, A);
      Assert (B.Counts ("t-x") = (Fired => 1, Helped => 0), "it counts");
      Assert
        (Ask (B, "hurl", "wd", State => After_Error).Text = "", "once");
   end A_Leftover_Trigger;

   procedure Stops_A_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "git push");

      function Stopped_By
        (Episode : String := "s1"; State : Situation := Before_Irreversible)
         return String
      is
         M : constant Maybe_Fragment :=
           Stopping
             (B,
              (+"git push origin", +"", +Episode, +"claude", State));
      begin
         return (if M.Found then To_String (M.Value.Id) else "");
      end Stopped_By;
   begin
      Learn (B, F);
      Assert (Stopped_By (State => Neither) = "", "not pinned");
      Assert (Stopped_By = "f-a", "but before something irreversible");
      F.Guess := True;
      Learn (B, F);
      Assert (Stopped_By = "", "a guess does not");
      F.Guess := False;
      Learn (B, F);
      Record_It (B, Ask (B, "git push", Episode => "s3"));
      Assert (Stopped_By ("s3") = "", "nor one that was shown already");

      Pin (B, "f-a");
      Assert (Stopped_By (State => Neither) = "f-a", "pinned in any state");
      Assert (Stopped_By ("s3") = "f-a", "and also when it was shown");
      Assert (Stopped_By = "f-a", "pinned");
      Assert (Stopped_By ("") = "", "no episode, so it would never end");
      Record_It (B, Ask (B, "git push"));
      Assert (Stopped_By = "f-a", "shown is not stopped");
      Apply
        (B,
         (Kind => Stopped, Episode => +"s1", Target => +"f-a", others => <>));
      Assert (Stopped_By = "", "once in an episode");
      Assert (Stopped_By ("s2") = "f-a", "in another episode");

      F.Foreign := True;
      Learn (B, F);
      Assert (B.Pins.Contains ("f-a"), "still pinned");
      Assert (Stopped_By ("s2") = "", "a foreign one never stops");
   end Stops_A_Command;

   --  Two fragments about wd, of which f-a brings up f-b: f-a wakes by
   --  "hurl" or by "curl with flags", and f-b by "helm" beside "token with
   --  chart".
   function Two_Linked
     (Is_Private : Boolean := False; Any : Boolean := True) return Base.Base
   is
      F : Fragments.Fragment := A_Fragment ("b", "helm", Topic => "wd");
      A : Fragments.Fragment := A_Fragment ("a", "hurl", Topic => "wd");
   begin
      A.Triggers.Append
        (Fragments.Trigger'
           (Id => +"t-c", Terms => One ("curl with flags"), others => <>));
      F.Is_Private := Is_Private;
      F.Triggers (1).Any := Any;
      F.Triggers (1).State := After_Error;
      F.Triggers (1).Terms.Append (+"token with chart");
      return B : Base.Base do
         Learn (B, A);
         Learn (B, F);
         Apply
           (B,
            (Kind   => Linked,
             Target => +"f-a",
             Other  => +"f-b",
             others => <>));
      end return;
   end Two_Linked;

   procedure A_Link_Wakes_By_A_Word (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base := Two_Linked;
      A : Answer;
   begin
      Assert (Ask (B, "the chart", "wd").Text = "", "nothing was shown");
      Record_It (B, Ask (B, "hurl", "wd"));
      Assert (Targets (Ask (B, "the chart", "wd")) = "f-b ", "at its topic");
      Assert (Targets (Ask (B, "the chart", "syn")) = "f-b ", "away from it");
      Assert (Targets (Ask (B, "the chart")) = "f-b ", "without a topic");
      Assert (Ask (B, "go with it", "wd").Text = "", "not a common word");
      Assert (Ask (B, "something else", "wd").Text = "", "no word of it");
      Assert
        (Ask (B, "the chart", "wd", Episode => "s2").Text = "",
         "another episode");

      A := Ask (B, "the chart", "syn");
      Assert (A.Fired.Length = 1, "one entry");
      Assert (A.Fired.First_Element.Trigger_Id = "", "without a trigger");
      Record_It (B, A);
      Assert (not B.Counts.Contains ("t-b"), "its trigger counts nothing");
      Assert (Ask (B, "the chart", "wd").Text = "", "once in an episode");

      Apply
        (B,
         (Kind    => Episode_Began,
          Episode => +"s1",
          Cleared => True,
          others  => <>));
      Assert (Ask (B, "the chart", "wd").Text = "", "not after a clear");
      Record_It (B, Ask (B, "hurl", "wd"));
      Assert
        (Targets (Ask (B, "the chart", "wd")) = "f-b ",
         "until the other one is shown again");

      A := Ask (B, "helm: token with chart", "wd");
      Assert
        (A.Fired.Length = 1 and then A.Fired.First_Element.Trigger_Id = "t-b",
         "a trigger that fits counts as ever");
   end A_Link_Wakes_By_A_Word;

   procedure What_A_Link_Does_Not_Do (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base := Two_Linked (Any => False);

      function Stops (Text : String) return Boolean is
        (Stopping
           (B, (+Text, +"wd", +"s1", +"claude", Before_Irreversible)).Found);
   begin
      Record_It (B, Ask (B, "hurl", "wd"));
      Assert (Ask (B, "the chart", "wd").Text = "", "another state");
      Assert
        (Targets (Ask (B, "the chart", "wd", State => After_Error)) = "f-b ",
         "its state");

      B := Two_Linked (Is_Private => True);
      Record_It (B, Ask (B, "hurl", "wd"));
      Assert (Ask (B, "the chart", "syn").Text = "", "a private one away");
      Assert
        (Targets (Ask (B, "the chart", "wd")) = "f-b ", "a private one here");

      B := Two_Linked;
      Record_It (B, Ask (B, "helm token with chart", "wd"));
      Assert (Ask (B, "the flags", "wd").Text = "", "one way only");

      B := Two_Linked;
      Record_It (B, Ask (B, "hurl", "wd"));
      Assert (not Stops ("the chart"), "it stops no command");
      Assert (Stops ("helm token with chart"), "a trigger that fits does");
   end What_A_Link_Does_Not_Do;

   procedure Answers_A_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment;

      function Found
        (Query   : String;
         Topic   : String := "";
         Limit   : Positive := 5) return String
      is
         Result : Unbounded_String;
      begin
         for F of Find (B, Query, Topic, Limit) loop
            Append (Result, F.Id & " ");
         end loop;
         return To_String (Result);
      end Found;
   begin
      F := A_Fragment ("a", "jq");
      F.Text := +"Hurl prints the token with every answer.";
      Learn (B, F);
      F := A_Fragment ("b", "hurl");
      F.Text := +"Not on the way out.";
      Learn (B, F);
      F := A_Fragment ("c", "helm", Topic => "wd");
      F.Text := +"Token of the chart.";
      Learn (B, F);
      Assert (Found ("Does hurl print it?") = "f-b f-a ", "a trigger first");
      Assert
        (Found ("hurl token prints") = "f-a f-b f-c ", "more words first");
      Assert (Found ("hurl token prints", Limit => 1) = "f-a ", "the limit");
      Assert (Found ("jq") = "f-a ", "a short word of a trigger");
      Assert (Found ("what is the way with every") = "", "common words");
      Assert (Found ("token") = "f-a f-c ", "that at home first");
      Assert (Found ("token", "wd") = "f-c f-a ", "both at home");
      Assert (Found ("") = "", "no question");
   end Answers_A_Question;

   procedure An_Experience_Wakes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      E : Experiences.Experience :=
        An_Experience ("a", "stop hook", Topic => "wd");
      A : Answer;
   begin
      E.What.Triggers.Append
        (Fragments.Trigger'
           (Id => +"t-a2", Terms => One ("nudge"), others => <>));
      Remember (B, E);
      Assert (Targets (Ask (B, "the stop hook", "wd")) = "e-a ", "its matter");
      Assert (Targets (Ask (B, "a nudge", "wd")) = "e-a ", "a further cue");
      Assert (Ask (B, "the hook", "wd").Text = "", "half of the matter");
      Assert
        (Has
           (Ask (B, "stop hook", "syn"),
            "- Check first (a memory of 2026-12-23): stop hook: About wd: "),
         "elsewhere it says what it is about");
      Assert
        (Ask (B, "stop hook", "wd", Episode => "s0").Text = "",
         "the episode that wrote it");
      Assert
        (Ask (B, "stop hook", "wd", Episode => "s0", Origin => "codex").Text
         /= "",
         "an episode of another harness with the same id");

      A := Ask (B, "nudge of the stop hook", "wd");
      Assert (A.Fired.Length = 2, "an entry for each trigger that fitted");
      Assert
        (A.Fired (1).Trigger_Id = "t-a"
         and then A.Fired (2).Trigger_Id = "t-a2",
         "their triggers");
      Record_It (B, A);
      Assert (Ask (B, "stop hook", "wd").Text = "", "once in an episode");
      Assert
        (Ask (B, "stop hook", "wd", Episode => "s2").Text /= "",
         "again in another");
      Assert
        (not Stopping
               (B,
                (+"stop hook", +"wd", +"s2", +"claude",
                 Before_Irreversible)).Found,
         "it stops no command");
   end An_Experience_Wakes;

   procedure One_Experience_After_The_Facts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Learn (B, A_Fragment ("a", "hurl"));
      Learn (B, A_Fragment ("b", "hurl"));
      Add_Note (B, "n", "wd-1", "One");
      Add_Name (B, One ("TKT-1"), True, "n");
      --  In the order of the instants, not of the texts: the times of "x" and
      --  "z" are 09:30 and 09:00 in UTC.
      Remember (B, An_Experience ("x", "hurl", "2026-12-23T09:30:00Z"));
      Remember (B, An_Experience ("y", "hurl", "2026-12-22T10:00:00Z"));
      Remember (B, An_Experience ("z", "hurl", "2026-12-23T10:00:00+01:00"));
      --  How often a trigger helped does not count here.
      B.Counts.Include ("t-y", (Fired => 4, Helped => 4));
      Assert
        (Targets (Ask (B, "hurl TKT-1")) = "f-b f-a e-x n ",
         "beyond the number of facts, before the note, the newest: "
         & Targets (Ask (B, "hurl TKT-1")));
      Record_It (B, Ask (B, "hurl"));
      Assert (Targets (Ask (B, "hurl")) = "e-z ", "then the next one");
   end One_Experience_After_The_Facts;

   procedure Lines_Of_Experiences (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (Kind : Experiences.Experience_Kind; Start, Message : String)
      is
         B : Base.Base;
         A : Answer;
      begin
         Remember (B, An_Experience ("a", "Stop hook", Kind => Kind));
         A := Ask (B, "stop hook");
         Assert
           (A.Text
            = Heading & LF & "- Check first (" & Start
              & " of 2026-12-23): Stop hook: Text of a [e-a; "
              & "episode claude:s0]",
            Message & ": " & To_String (A.Text));
      end Check;

      E : Experiences.Experience := An_Experience ("a", "hurl");
   begin
      Check (Experiences.Happened, "a memory", "what happened");
      Check (Experiences.Small, "a memory", "a small thing");
      Check (Experiences.Open_Point, "an open point", "open");
      Check (Experiences.Closed_Point, "a closed point", "closed");
      E.What.Text := +("One" & LF & "- two");
      Assert
        (Memory_Line (E, +"")
         = "- Check first (a memory of 2026-12-23): hurl: One" & LF
           & "  - two [e-a; episode claude:s0]",
         "a further line is indented");
   end Lines_Of_Experiences;

   procedure The_Stand_At_The_Start (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;

      Line : constant String :=
        LF & "- Check first (where wd stood on 2026-12-23): "
        & "Text of a [e-a; episode claude:s0]";
   begin
      Remember
        (B, An_Experience ("a", "", Kind => Experiences.Stand,
                           Topic => "wd"));
      Remember (B, An_Experience ("b", "hurl", Topic => "wd"));
      Assert (At_Start (B, +"wd") = Line, "only the stand");
      Assert (At_Start (B, +"syn") = "", "another topic");
      Assert (At_Start (B, +"") = "", "no topic");
      Learn (B, A_Fragment ("p", "helm"));
      Pin (B, "f-p");
      Assert
        (At_Start (B, +"wd")
         = LF & "- Take care: Text of p [f-p; episode claude:s0]" & Line,
         "after the pins");
      Remember (B, An_Experience ("c", "", Kind => Experiences.Stand));
      Assert
        (Ada.Strings.Fixed.Index (At_Start (B, +"wd"), "e-c") = 0,
         "a stand without a topic is for no other");
      Assert
        (Has_Line
           (At_Start (B, +""),
            "- Check first (where things stood on 2026-12-23): "),
         "and does not name one");
   end The_Stand_At_The_Start;

   procedure A_Stand_Wakes_By_Its_Topic (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  What an episode at Here gets when it says Text and there is a stand
      --  of Topic.
      function Said
        (Text, Here : String;
         Topic      : String := "wd";
         Is_Private : Boolean := False) return String
      is
         B : Base.Base;
         E : Experiences.Experience :=
           An_Experience ("a", "", Kind => Experiences.Stand, Topic => Topic);
      begin
         E.What.Is_Private := Is_Private;
         E.What.Triggers.Append
           (Fragments.Trigger'
              (Id => +"t-a", Terms => One (Topic), others => <>));
         Remember (B, E);
         return To_String (Ask (B, Text, Here).Text);
      end Said;
   begin
      Assert
        (Has_Line
           (Said ("go on with wd", ""), "- Check first (where wd stood on "),
         "its name is enough without a topic");
      Assert
        (Said ("go on with wd", "syn") = "", "but not at another topic");
      Assert
        (Has_Line
           (Said ("the tax return", "syn", "tax return"),
            "- Check first (where tax return stood on "),
         "where it has to be clear by itself");
      Assert (Said ("wd", "wd") = "", "at home it was given at the start");
      Assert (Said ("wd", "", Is_Private => True) = "", "a private one");
   end A_Stand_Wakes_By_Its_Topic;

   procedure A_Question_Finds_Experience (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      E : Experiences.Experience := An_Experience ("a", "jq");

      function Found (Query : String; Topic : String := "") return String is
         Result : Unbounded_String;
      begin
         for F of Find (B, Query, Topic, 5, Layers.Experience) loop
            Append (Result, F.Id & " ");
         end loop;
         return To_String (Result);
      end Found;
   begin
      Learn (B, A_Fragment ("f", "hurl"));
      --  Only the matter has the word.
      E.What.Triggers.Clear;
      Remember (B, E);
      Assert (Found ("What about jq?") = "e-a ", "the matter");
      E := An_Experience ("b", "helm", "2026-12-20T10:00:00Z");
      E.What.Text := +"The token of hurl is printed.";
      Remember (B, E);
      Assert (Found ("token") = "e-b ", "the text");
      Remember (B, An_Experience ("c", "hurl", "2026-12-19T10:00:00Z"));
      Assert (Found ("hurl") = "e-c e-b ", "the matter before the text");
      Remember (B, An_Experience ("d", "hurl", "2026-12-21T10:00:00Z"));
      Assert (Found ("hurl") = "e-d e-c e-b ", "the last changed first");
      Remember (B, An_Experience ("e", "hurl", Topic => "wd"));
      Assert (Found ("hurl") = "e-d e-c e-e e-b ", "those at home first");
      Assert (Found ("hurl", "wd") = "e-e e-d e-c e-b ", "also there");
      Assert
        (Natural (Find (B, "hurl", "", 5).Length) = 1, "the facts as before");
   end A_Question_Finds_Experience;

   procedure A_Question_Finds_Intentions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B     : Base.Base;
      Items : Intentions.Intention_Vectors.Vector;

      procedure Add
        (Name       : String;
         Made       : String  := "2026-01-05T10:00:00Z";
         Last_Day   : String  := "";
         Topic      : String  := "";
         Is_Private : Boolean := False)
      is
         N : Intentions.Intention;
      begin
         N.What := A_Fragment (Name, "wrappers", Topic);
         N.What.Id := +("i-" & Name);
         N.What.Title := +"wrappers";
         N.What.Is_Private := Is_Private;
         N.Made := +Made;
         N.When_Due.Last_Day := +Last_Day;
         Items.Append (N);
         Base.Set_Intentions (B, Items);
      end Add;

      function Found
        (Today : String := "2026-01-10"; Here : String := "") return String
      is
         Result : Unbounded_String;
      begin
         for F of
           Find (B, "the wrappers", Here, 9, Layers.Intentions, Today)
         loop
            Append (Result, F.Id & " ");
         end loop;
         return To_String (Result);
      end Found;
   begin
      Add ("a");
      Add ("b", Made => "2026-01-06T10:00:00Z", Last_Day => "2026-01-10");
      Assert (Found = "i-b i-a ", "open ones, the last made first: " & Found);
      Assert (Found ("2026-01-11") = "i-a ", "a missed one is left out");
      Add
        ("c", Made => "2026-01-07T10:00:00Z", Topic => "wd",
         Is_Private => True);
      Assert (Found = "i-b i-a ", "a private one elsewhere: " & Found);
      Assert (Found (Here => "wd") = "i-c i-b i-a ", "and at its topic");
   end A_Question_Finds_Intentions;

   --  Adds the intention i-Name, cued by "wrappers", to those of B.
   procedure Intend
     (B          : in out Base.Base;
      Name       : String;
      Made       : String  := "2026-01-05T10:00:00Z";
      First_Day  : String  := "";
      Last_Day   : String  := "";
      Topic      : String  := "";
      Is_Private : Boolean := False;
      Source     : String  := "episode claude:s0";
      Command    : String  := "")
   is
      N     : Intentions.Intention;
      Items : Intentions.Intention_Vectors.Vector;
   begin
      N.What := A_Fragment (Name, "wrappers", Topic, Source);
      N.What.Id := +("i-" & Name);
      N.What.Title := +"wrappers";
      N.What.Is_Private := Is_Private;
      N.Made := +Made;
      N.When_Due.First_Day := +First_Day;
      N.When_Due.Last_Day := +Last_Day;
      N.When_Due.Command := +Command;
      for Old of B.Intentions loop
         Items.Append (Old);
      end loop;
      Items.Append (N);
      Base.Set_Intentions (B, Items);
   end Intend;

   function Ask_On
     (B       : Base.Base;
      Today   : String;
      Text    : String := "check the wrappers";
      Topic   : String := "";
      Episode : String := "s1";
      State   : Situation := Neither) return Answer is
     (Look_Up (B, (+Text, +Topic, +Episode, +"claude", State), 2, Today));

   procedure An_Intention_Wakes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Intend (B, "a", First_Day => "2026-02-01", Last_Day => "2026-02-28");
      Assert
        (Targets (Ask_On (B, "2026-01-10")) = "i-a ",
         "also before it is due");
      Assert
        (Targets (Ask_On (B, "2026-02-28")) = "i-a ", "on its last day");
      Assert (Ask_On (B, "2026-03-01").Text = "", "a missed one is silent");
      Assert
        (Ask_On (B, "2026-01-10", Text => "something else").Text = "",
         "only by its cue");
      Assert
        (Ask_On (B, "2026-01-10", Episode => "s0").Text = "",
         "not in the session that wrote it");
      declare
         First : constant Answer := Ask_On (B, "2026-01-10");
      begin
         Assert
           (First.Fired.Length = 1
            and then First.Fired (1).Trigger_Id = "t-a",
            "what fired");
         Record_It (B, First);
      end;
      Assert (Ask_On (B, "2026-01-10").Text = "", "once in a session");
      Assert
        (Targets (Ask_On (B, "2026-01-10", Episode => "s2")) = "i-a ",
         "and again in another");
      --  As a session is that was shown it as due, by no trigger.
      Apply
        (B,
         (Kind => Fired, Episode => +"s3", Target => +"i-a", others => <>));
      Assert
        (Ask_On (B, "2026-01-10", Episode => "s3").Text = "",
         "not after it was shown as due");
   end An_Intention_Wakes;

   procedure One_Intention_By_Topic (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Learn (B, A_Fragment ("f", "wrappers"));
      Remember (B, An_Experience ("e", "wrappers"));
      Intend (B, "a");
      Intend (B, "b", Made => "2026-01-06T10:00:00Z");
      Intend
        (B, "p", Made => "2026-01-07T10:00:00Z", Topic => "wd",
         Is_Private => True);
      Assert
        (Targets (Ask_On (B, "2026-01-10")) = "f-f e-e i-b ",
         "one, the last made, after the other layers: "
         & Targets (Ask_On (B, "2026-01-10")));
      Assert
        (Targets (Ask_On (B, "2026-01-10", Topic => "wd")) = "f-f e-e i-p ",
         "a private one only at its topic");
      declare
         Other : Base.Base;
      begin
         Intend (Other, "c", Topic => "wd");
         Assert
           (Ask_On (Other, "2026-01-10").Text = "",
            "elsewhere one common word is not enough");
         Assert
           (Targets (Ask_On (Other, "2026-01-10", Topic => "wd")) = "i-c ",
            "at its topic it is");
      end;
   end One_Intention_By_Topic;

   procedure Lines_Of_Intentions (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Intend (B, "a", Last_Day => "2026-02-28");
      Assert
        (To_String (Ask_On (B, "2026-01-10").Text)
         = Heading & LF
           & "- Check first (an intention of 2026-01-05): wrappers: "
           & "Text of a (until 2026-02-28) [i-a; episode claude:s0]",
         "the line: " & To_String (Ask_On (B, "2026-01-10").Text));
      Assert
        (Has
           (Ask_On (B, "2026-01-10", State => Before_Irreversible),
            "(an intention of 2026-01-05; can't be taken back)"),
         "before what can't be taken back");
   end Lines_Of_Intentions;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Lookups");
   end Name;

   procedure Intentions_At_The_Start (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;

      function Line (Name : String; Rest : String := "") return String is
        (LF & "- Check first (an intention of 2026-01-05): wrappers: Text of "
         & Name & Rest & " [i-" & Name & "; episode claude:s0]");
   begin
      Intend (B, "a", Last_Day => "2026-01-10", Topic => "wd");
      Assert
        (At_Start (B, +"wd", "2026-01-10")
         = Line ("a", " (until 2026-01-10)"),
         "due on its last day: " & At_Start (B, +"wd", "2026-01-10"));
      Assert (At_Start (B, +"wd", "2026-01-11") = "", "over, so not due");
      Assert (At_Start (B, +"wd") = "", "without a day");
      Assert (At_Start (B, +"syn", "2026-01-10") = "", "another topic");
      Assert (At_Start (B, +"", "2026-01-10") = "", "a session without one");

      B := (others => <>);
      Intend (B, "b", First_Day => "2026-01-12", Topic => "wd");
      Assert (At_Start (B, +"wd", "2026-01-11") = "", "not yet due");
      Assert
        (At_Start (B, +"wd", "2026-01-12")
         = Line ("b", " (from 2026-01-12)"),
         "from its first day");

      B := (others => <>);
      Intend (B, "n");
      Intend (B, "o", Topic => "wd");
      Assert (At_Start (B, +"", "2026-01-10") = Line ("n"), "no topic");
      Assert
        (At_Start (B, +"wd", "2026-01-10") = Line ("o"),
         "one without a topic is not for a topic");

      --  Shown before, by the session itself or another.
      Apply
        (B, (Kind => Entries.Fired, Episode => +"s1", Target => +"i-o",
             others => <>));
      Assert
        (At_Start (B, +"wd", "2026-01-10") = Line ("o"), "at every start");

      B := (others => <>);
      Intend (B, "c", Made => "2026-01-04T10:00:00Z", Topic => "wd");
      Intend (B, "d", Topic => "wd");
      Assert
        (Ada.Strings.Fixed.Index (At_Start (B, +"wd", "2026-01-10"), "i-d")
         < Ada.Strings.Fixed.Index (At_Start (B, +"wd", "2026-01-10"), "i-c"),
         "the last made first");

      B := (others => <>);
      Intend (B, "m", Last_Day => "2026-01-09", Topic => "wd");
      declare
         Missed : Intentions.Intention_Vectors.Vector;
      begin
         Missed.Append (B.Intentions ("i-m"));
         Assert
           (At_Start (B, +"wd", "2026-01-10", Missed)
            = LF & "- Missed and now forgotten, an intention of 2026-01-05: "
              & "wrappers: Text of m (until 2026-01-09)",
            "a missed one: " & At_Start (B, +"wd", "2026-01-10", Missed));
      end;
   end Intentions_At_The_Start;

   procedure Intentions_Stop_A_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;

      function Held
        (Text    : String := "git merge main";
         Today   : String := "2026-01-10";
         Topic   : String := "";
         Episode : String := "s1") return String
      is
         Result : Unbounded_String;
      begin
         for I of
           Stopping_Intentions
             (B, (+Text, +Topic, +Episode, +"claude", Neither), Today,
              Synapse.Brain.Agents.Situations.Runs'Access)
         loop
            Append (Result, I.What.Id & " ");
         end loop;
         return To_String (Result);
      end Held;
   begin
      Intend
        (B, "a", First_Day => "2026-01-08", Last_Day => "2026-01-10",
         Command => "git merge");
      Intend (B, "n");
      Assert (Held = "i-a ", "only one with a command: " & Held);
      Assert (Held (Text => "git log") = "", "another command");
      Assert (Held (Today => "2026-01-07") = "", "not yet due");
      Assert (Held (Today => "2026-01-11") = "", "missed");
      Assert (Held (Topic => "wd") = "", "one without a topic, elsewhere");
      Assert (Held (Episode => "") = "", "without a session");

      Intend
        (B, "b", Made => "2026-01-06T10:00:00Z", Topic => "wd",
         Command => "git merge");
      Assert (Held (Topic => "wd") = "i-b ", "exactly its topic");
      Assert (Held = "i-a ", "and not without one");

      Apply
        (B,
         (Kind => Fired, Episode => +"s1", Target => +"i-a", others => <>));
      Assert (Held = "i-a ", "also when it was shown");
      Apply
        (B,
         (Kind => Entries.Stopped, Episode => +"s1", Target => +"i-a",
          others => <>));
      Assert (Held = "", "once in a session");
      Assert (Held (Episode => "s2") = "i-a ", "and again in another");

      Intend
        (B, "c", Made => "2026-01-06T10:00:00Z", Command => "git merge");
      Assert (Held (Episode => "s2") = "i-c i-a ", "all, the last made first");
   end Intentions_Stop_A_Command;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, All_Terms_Occur'Access, "All terms have to occur");
      Register_Routine
        (T, State_And_Origin'Access, "The state and the origin fit");
      Register_Routine
        (T, The_Place_Is_A_Cue'Access, "The place is one more cue");
      Register_Routine
        (T, What_Is_Private'Access, "What is private stays at its topic");
      Register_Routine
        (T, A_Stand_Wakes_By_Its_Topic'Access,
         "A stand wakes by the name of its topic");
      Register_Routine (T, Once_In_A_Episode'Access, "Once in an episode");
      Register_Routine
        (T, The_Words_That_Were_There'Access, "The words that were there");
      Register_Routine
        (T, The_Strongest_First'Access, "The strongest come first");
      Register_Routine
        (T, Lines_Of_Fragments'Access, "The lines of fragments");
      Register_Routine
        (T, The_Level_Follows_The_Request'Access,
         "The level follows the request");
      Register_Routine
        (T, The_Level_Changes_No_Order'Access,
         "The level changes no order");
      Register_Routine
        (T, A_Ticket_In_Passing'Access, "A ticket number in passing");
      Register_Routine (T, A_Title'Access, "The words of a title");
      Register_Routine (T, Which_Note'Access, "Which note gets the line");
      Register_Routine (T, A_Leftover_Trigger'Access, "A leftover trigger");
      Register_Routine (T, Stops_A_Command'Access, "What stops a command");
      Register_Routine
        (T, A_Link_Wakes_By_A_Word'Access, "A link wakes by a word");
      Register_Routine
        (T, What_A_Link_Does_Not_Do'Access, "What a link does not do");
      Register_Routine (T, Answers_A_Question'Access, "A question");
      Register_Routine
        (T, An_Experience_Wakes'Access, "What wakes an experience");
      Register_Routine
        (T, One_Experience_After_The_Facts'Access,
         "One experience after the facts");
      Register_Routine
        (T, Lines_Of_Experiences'Access, "The lines of experiences");
      Register_Routine
        (T, The_Stand_At_The_Start'Access, "The stand at the start");
      Register_Routine
        (T, A_Question_Finds_Experience'Access,
         "A question finds experience");
      Register_Routine
        (T, A_Question_Finds_Intentions'Access,
         "A question finds intentions");
      Register_Routine
        (T, Intentions_At_The_Start'Access,
         "Intentions at the start of an episode");
      Register_Routine
        (T, Intentions_Stop_A_Command'Access,
         "Intentions that stop a command");
      Register_Routine
        (T, An_Intention_Wakes'Access, "What wakes an intention");
      Register_Routine
        (T, One_Intention_By_Topic'Access,
         "One intention, by topic and privacy");
      Register_Routine
        (T, Lines_Of_Intentions'Access, "The lines of intentions");
   end Register_Tests;

end Synapse.Brain.Lookups.Tests;
