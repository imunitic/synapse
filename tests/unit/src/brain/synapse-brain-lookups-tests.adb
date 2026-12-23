with Ada.Containers;
with Ada.Strings.Fixed;
with AUnit.Assertions;

with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Lookups.Tests is

   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type Base.Count;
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
      Project : String := "";
      Source  : String := "session claude s0") return Fragments.Fragment
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms := One (Cue);
      F.Id := +("f-" & Name);
      F.Text := +("Text of " & Name);
      F.Project := +Project;
      F.Source := +Source;
      F.Triggers.Append (T);
      return F;
   end A_Fragment;

   procedure Learn (B : in out Base.Base; F : Fragments.Fragment) is
   begin
      Apply
        (B,
         (Kind => Fragment_Made, Session => +"s0", Made => F, others => <>));
   end Learn;

   procedure Pin (B : in out Base.Base; Id : String) is
   begin
      Apply (B, (Kind => Pinned, Target => +Id, others => <>));
   end Pin;

   procedure Add_Note
     (B       : in out Base.Base;
      Locator : String;
      Id      : String;
      Title   : String;
      Project : String := "")
   is
   begin
      B.Items.Include
        (Locator,
         Source.Item'
           (Id      => +Id,
            Title   => +Title,
            Project => +Project,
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
      Project : String := "";
      Session : String := "s1";
      Harness : Harness_Kind := Claude;
      State   : Situation := Neither;
      Shown   : Positive := 2) return Answer is
     (Look_Up (B, (+Text, +Project, +Session, Harness, State), Shown));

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

   procedure State_And_Harness (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment := A_Fragment ("a", "hurl");
   begin
      F.Triggers (1).Any := False;
      F.Triggers (1).State := After_Error;
      Learn (B, F);
      F := A_Fragment ("b", "helm");
      F.Triggers (1).Harness := Codex;
      Learn (B, F);
      Assert (Targets (Ask (B, "hurl")) = "", "another state");
      Assert
        (Targets (Ask (B, "hurl", State => After_Error)) = "f-a ",
         "its state");
      Assert (Targets (Ask (B, "helm")) = "", "another harness");
      Assert
        (Targets
           (Ask (B, "helm", Harness => Codex, State => Before_Undoable))
         = "f-b ",
         "its harness, in any state");
   end State_And_Harness;

   procedure Projects (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Learn (B, A_Fragment ("a", "hurl", Project => "wd"));
      Learn (B, A_Fragment ("b", "helm"));
      Assert (Targets (Ask (B, "hurl", "wd")) = "f-a ", "its project");
      Assert (Ask (B, "hurl", "syn").Text = "", "silent in another");
      Assert (Ask (B, "hurl").Text = "", "silent without a project");
      Assert (Targets (Ask (B, "helm", "syn")) = "f-b ", "a general one");
   end Projects;

   procedure Once_In_A_Session (T : in out Test_Cases_Class) is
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
             Harness    => Claude,
             Session    => +"s1",
             Project    => +"wd",
             Target     => +"f-a",
             Trigger_Id => +"t-a")),
         "the entry");
      Record_It (B, A);
      Assert (Ask (B, "hurl").Text = "", "not again");
      Assert (Ask (B, "hurl", Session => "s2").Text /= "", "another session");
      Apply
        (B,
         (Kind    => Session_Started,
          Session => +"s1",
          Cleared => True,
          others  => <>));
      Assert (Ask (B, "hurl").Text /= "", "again after a clear");
   end Once_In_A_Session;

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

      --  The heads of two lists have the same place, so the id decides.
      B.Counts.Clear;
      Learn (B, A_Fragment ("0", "hurl", Project => "wd"));
      Assert
        (Targets (Ask (B, "hurl", "wd")) = "f-0 f-c ", "by id at the end");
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
      F.Source := +"session codex s7";
      F.Title := +"";
      Learn (B, F);
      Check
        ("- Others wrote: One" & LF & "  - two [f-a; session codex s7]",
         "from others, in two lines");
      F.Foreign := False;
      F.Guess := True;
      F.Text := +"One";
      F.Source := +"";
      Learn (B, F);
      Check ("- A guess, check before use: One [f-a]", "a guess, note gone");
   end Lines_Of_Fragments;

   procedure A_Ticket_In_Passing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      A : Answer;
   begin
      Add_Note (B, "n/a.md", "wd-1", "Plan of TKT-73", Project => "wd");
      Add_Name (B, One ("TKT-73"), True, "n/a.md");
      A := Ask (B, "do it like in tkt-73, please", "syn");
      Assert
        (A.Text
         = Heading
           & LF
           & "- There is a note about TKT-73: wd-1 ""Plan of TKT-73"", "
           & "synapse vault-read ""n/a.md""",
         "one line, in another project: " & To_String (A.Text));
      Assert (Targets (A) = "n/a.md ", "the entry");
      Assert (A.Fired.First_Element.Trigger_Id = "", "no trigger");
      Record_It (B, A);
      Assert (Ask (B, "TKT-73").Text = "", "once in a session");
      Assert (Ask (B, "TKT-73", Session => "s2").Text /= "", "in another");
      Assert (Ask (B, "TKT-7", Session => "s2").Text = "", "another number");
   end A_Ticket_In_Passing;

   procedure A_Title (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B    : Base.Base;
      Pair : Core.Text_Lists.Vector := One ("cache");
   begin
      Pair.Append (+"gradle");
      Add_Note (B, "a", "wd-1", "Gradle cache", Project => "wd");
      Add_Note (B, "b", "syn-1", "Cache of Gradle", Project => "syn");
      Add_Name (B, Pair, False, "a", "b");
      Assert (Ask (B, "the gradle", "wd").Text = "", "one of two words");
      Assert (Ask (B, "gradle cache", "x").Text = "", "another project");
      Assert
        (Has
           (Ask (B, "gradle cache", "syn"),
            "- There is a note about cache and gradle: syn-1 "),
         "only the note of the project counts");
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
      Add_Note (B, "a", "wd-1", "One", Project => "wd");
      L.Trigger := A_Fragment ("x", "hurl").Triggers (1);
      L.Trigger.Any := False;
      L.Trigger.State := After_Error;
      L.Locator := +"a";
      L.Project := +"wd";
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

      function Stopped_By (Session : String := "s1") return String is
         M : constant Maybe_Fragment :=
           Stopping
             (B,
              (+"git push origin", +"", +Session, Claude, Before_Undoable));
      begin
         return (if M.Found then To_String (M.Value.Id) else "");
      end Stopped_By;
   begin
      Learn (B, F);
      Assert (Stopped_By = "", "not pinned");
      Pin (B, "f-a");
      Assert (Stopped_By = "f-a", "pinned");
      Assert (Stopped_By ("") = "", "no session, so it would never end");
      Record_It (B, Ask (B, "git push"));
      Assert (Stopped_By = "f-a", "shown is not stopped");
      Apply
        (B,
         (Kind => Stopped, Session => +"s1", Target => +"f-a", others => <>));
      Assert (Stopped_By = "", "once in a session");
      Assert (Stopped_By ("s2") = "f-a", "in another session");

      F.Foreign := True;
      Learn (B, F);
      Assert (B.Pins.Contains ("f-a"), "still pinned");
      Assert (Stopped_By ("s2") = "", "a foreign one never stops");
   end Stops_A_Command;

   procedure Answers_A_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
      F : Fragments.Fragment;

      function Found
        (Query   : String;
         Project : String := "";
         Limit   : Positive := 5) return String
      is
         Result : Unbounded_String;
      begin
         for F of Find (B, Query, Project, Limit) loop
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
      F := A_Fragment ("c", "helm", Project => "wd");
      F.Text := +"Token of the chart.";
      Learn (B, F);
      Assert (Found ("Does hurl print it?") = "f-b f-a ", "a trigger first");
      Assert (Found ("hurl token prints") = "f-a f-b ", "more words first");
      Assert (Found ("hurl token prints", Limit => 1) = "f-a ", "the limit");
      Assert (Found ("jq") = "f-a ", "a short word of a trigger");
      Assert (Found ("what is the way with every") = "", "common words");
      Assert (Found ("token") = "f-a ", "not of another project");
      Assert (Found ("token", "wd") = "f-c f-a ", "of its project too");
      Assert (Found ("") = "", "no question");
   end Answers_A_Question;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Lookups");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, All_Terms_Occur'Access, "All terms have to occur");
      Register_Routine
        (T, State_And_Harness'Access, "The state and the harness fit");
      Register_Routine
        (T, Projects'Access, "A fragment is silent in another project");
      Register_Routine (T, Once_In_A_Session'Access, "Once in a session");
      Register_Routine
        (T, The_Strongest_First'Access, "The strongest come first");
      Register_Routine
        (T, Lines_Of_Fragments'Access, "The lines of fragments");
      Register_Routine
        (T, A_Ticket_In_Passing'Access, "A ticket number in passing");
      Register_Routine (T, A_Title'Access, "The words of a title");
      Register_Routine (T, Which_Note'Access, "Which note gets the line");
      Register_Routine (T, A_Leftover_Trigger'Access, "A leftover trigger");
      Register_Routine (T, Stops_A_Command'Access, "What stops a command");
      Register_Routine (T, Answers_A_Question'Access, "A question");
   end Register_Tests;

end Synapse.Brain.Lookups.Tests;
