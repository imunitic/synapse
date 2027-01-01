with Ada.Directories;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Clock;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Light_Sleeps;
with Synapse.Brain.Lists;
with Synapse.Brain.Lookups;
with Synapse.Brain.Memory_Source;
with Synapse.Brain.Personalities;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Core.Decimal_Image;
with Synapse.Core.JSON;
with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Sleeps.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Harness_Kind;
   use Synapse.Test_Scratch;
   use type Entries.Entry_Kind;

   package Process_Runner renames Synapse.Ports.Process_Runner;
   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   ---------------------------------------------------------------------------
   --  The scripted model
   ---------------------------------------------------------------------------

   type Question is (Replay, Condense, Narrow, Compare, Same, Dream);

   type Answers is array (Question) of Core.Text_Lists.Vector;

   --  Gives the answers to each kind of question in their order, and one
   --  that finds nothing when there are no more.
   type Scripted is limited new Model with record
      Says    : Answers;
      Prompts : Core.Text_Lists.Vector;
      Tokens  : Natural := 100;

      --  Every question fails.
      Broken  : Boolean := False;
      Quota   : Boolean := False;
   end record;

   function Kind_Of (Prompt : String) return Question is
     (if Has (Prompt, "numbered turns") then Replay
      elsif Has (Prompt, "knowledge base") then Condense
      elsif Has (Prompt, "pairs of short statements") then Compare
      elsif Has (Prompt, "list of memories") then Same
      elsif Has (Prompt, "three distant notes") then Dream
      else Narrow);

   overriding
   function Ask (M : in out Scripted; Prompt : String) return Models.Reply
   is
      Kind   : constant Question := Kind_Of (Prompt);
      Answer : Unbounded_String := +"{""fragments"":[]}";
   begin
      M.Prompts.Append (+Prompt);
      if M.Broken then
         return
           (Succeeded    => False,
            Tokens       => 0,
            Out_Of_Quota => M.Quota,
            Message      => +"claude: no");
      end if;
      if not M.Says (Kind).Is_Empty then
         Answer := M.Says (Kind).First_Element;
         M.Says (Kind).Delete_First;
      end if;
      return (Succeeded => True, Tokens => M.Tokens, Answer => Answer);
   end Ask;

   function Asked (M : Scripted; Kind : Question) return Natural is
      Result : Natural := 0;
   begin
      for Prompt of M.Prompts loop
         if Kind_Of (To_String (Prompt)) = Kind then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Asked;

   --  Starts nothing.
   type No_Runner is limited new Process_Runner.Runner with null record;

   overriding
   function Run
     (R       : in out No_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result is
     (raise Process_Runner.Process_Failure with "cannot run " & Program);

   ---------------------------------------------------------------------------
   --  A brain with sessions
   ---------------------------------------------------------------------------

   type World is limited record
      Dir    : Scratch := Make;
      From   : Memory_Source.Memory_Source;
      Model  : Scripted;
      Runner : No_Runner;
      Clock  : Adapters.Fake_Clock.Fake_Clock :=
        (Now => +"2026-02-01T10:00:00Z");
      Set    : Adapters.Brain_Settings.Settings;
   end record;

   function Root (W : World) return String is (Path (W.Dir, "wroot"));

   procedure Add (W : World; E : Entries.Item) is
      Whole : Entries.Item := E;
   begin
      if Whole.At_Time = "" then
         Whole.At_Time := +"2026-01-31T09:00:00Z";
      end if;
      Assert
        (Store.Add (Root (W), Entries.Entry_Vectors.To_Vector (Whole, 1)),
         "an entry");
   end Add;

   function Quoted (Text : String) return String is
     (JSON.To_String (JSON.Make_String (Text)));

   Stamp : constant String := """timestamp"":""2026-01-31T09:30:00.000Z""";

   --  Lines of a transcript of Claude Code.
   function Says (Text : String) return String is
     ("{""type"":""user"",""isSidechain"":false," & Stamp
      & ",""message"":{""role"":""user"",""content"":" & Quoted (Text)
      & "},""origin"":{""kind"":""human""},""promptSource"":""typed""}" & LF);

   function Runs
     (Command, Output : String; Failed : Boolean := False) return String is
     ("{""type"":""assistant"",""isSidechain"":false," & Stamp
      & ",""message"":{""role"":""assistant"",""content"":[{""type"":"
      & """tool_use"",""id"":""t1"",""name"":""Bash"",""input"":"
      & "{""command"":" & Quoted (Command) & "}}]}}" & LF
      & "{""type"":""user"",""isSidechain"":false," & Stamp
      & ",""message"":{""role"":""user"",""content"":[{""type"":"
      & """tool_result"",""tool_use_id"":""t1"",""content"":"
      & Quoted (Output) & ",""is_error"":"
      & (if Failed then "true" else "false") & "}]}}" & LF);

   --  The session Id of the project wd with this transcript.
   procedure Record_Session
     (W       : World;
      Id      : String;
      Text    : String;
      Harness : Harness_Kind := Claude;
      At_Time : String := "") is
   begin
      Adapters.File_Bytes.Write (Path (W.Dir, Id & ".jsonl"), Text);
      Add
        (W,
         (Kind       => Entries.Episode_Began,
          At_Time    => +At_Time,
          Origin     => Origin_Of (Harness),
          Episode    => +Id,
          Topic      => +"wd",
          Trace      => +Path (W.Dir, Id & ".jsonl"),
          others     => <>));
   end Record_Session;

   procedure Put_Note
     (W : in out World; Locator, Text, Changed : String) is
   begin
      W.From.Put
        ((Locator => +Locator,
          Title   => +("Title of " & Locator),
          Topic   => +"wd",
          Changed => +Changed,
          others  => <>),
         Text);
   end Put_Note;

   function Sleep
     (W : in out World; Harness : Models.Asked_Harness := Claude)
      return Outcome is
     (Run
        (Root (W), Harness, W.From, W.Model, W.Runner, W.Clock, [], W.Set));

   procedure Sleep_Well (W : in out World) is
      Ended : constant Outcome := Sleep (W);
   begin
      Assert
        (Ended.State = Done and then Ended.Problem = "",
         Ended.State'Image & " " & To_String (Ended.Problem));
   end Sleep_Well;

   function Base_Of (W : World) return Base.Base is
     (Store.Open (Root (W), W.Set).Base);

   function Recorded
     (W : World; Kind : Entries.Entry_Kind)
      return Entries.Entry_Vectors.Vector
   is
      Items  : Entries.Entry_Vectors.Vector;
      Next   : Natural;
      Result : Entries.Entry_Vectors.Vector;
   begin
      Record_File.Read_From (Store.Record_Path (Root (W)), 0, Items, Next);
      for E of Items loop
         if E.Kind = Kind then
            Result.Append (E);
         end if;
      end loop;
      return Result;
   end Recorded;

   function Count (W : World; Kind : Entries.Entry_Kind) return Natural is
     (Natural (Recorded (W, Kind).Length));

   --  The fragment "f-" with Name, made by hand from Source.
   procedure Learn
     (W : World; Name, Cue : String; Source : String := "")
   is
      F : Fragments.Fragment;
      T : Fragments.Trigger;
   begin
      T.Id := +("t-" & Name);
      T.Terms.Append (+Cue);
      F.Id := +("f-" & Name);
      F.Text := +("Text of " & Name);
      F.Source := +Source;
      F.Triggers.Append (T);
      Add (W, (Kind => Entries.Fragment_Made, Made => F, others => <>));
   end Learn;

   A_Lesson : constant String :=
     "{""used"":[],""corrections"":[4],""lessons"":[{""text"":"
     & """Run one test with just test-one."",""turn"":1,""cue"":"
     & "[""parser"",""tests""],""state"":""any""}]}";

   A_Session : constant String :=
     Says ("Run the parser tests") & Runs ("make test", "12 passed")
     & Says ("No, use just test-one");

   ---------------------------------------------------------------------------

   procedure A_Correction_Becomes_A_Fragment (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Record_Session (W, "s1", A_Session);
      W.Model.Says (Replay).Append (+A_Lesson);
      Sleep_Well (W);
      declare
         B : constant Base.Base := Base_Of (W);
         A : constant Lookups.Answer :=
           Lookups.Look_Up
             (B,
              (Text    => +"Run the parser tests",
               Topic   => +"wd",
               Episode => +"s2",
               Origin  => +"codex",
               others  => <>),
              2);
      begin
         Assert
           (Has (To_String (A.Text), "Run one test with just test-one."),
            "it wakes at the same prompt: " & To_String (A.Text));
         Assert
           (B.Fragments.First_Element.Source = "episode claude:s1",
            "its source");
         Assert (not B.Fragments.First_Element.Is_Private, "it is open");
         Assert
           (B.Episodes ("s1").Replayed = 4, "how far it was replayed");
         Assert (B.Last_Sleep ("claude") = "2026-02-01", "the day");
         Assert (B.Built = "2026-02-01T10:00:00Z", "a nap at the end");
      end;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Correction_Becomes_A_Fragment;

   procedure Only_New_Turns_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Record_Session (W, "s1", A_Session);
      W.Model.Says (Replay).Append (+A_Lesson);
      Sleep_Well (W);
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 1, "not a second time");

      Adapters.File_Bytes.Write
        (Path (W.Dir, "s1.jsonl"), A_Session & Says ("And the lexer"));
      W.Model.Says (Replay).Append (+A_Lesson);
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 2, "but its new turns");
      Assert
        (Has (To_String (W.Model.Prompts.Last_Element), "before [5]"),
         "the others are only there to understand them");
      Assert
        (Count (W, Entries.Fragment_Made) = 1, "a lesson once, not twice");
      Assert
        (Recorded (W, Entries.Replayed).Last_Element.Count = 5, "all five");

      Record_Session (W, "old", A_Session, At_Time => "2025-12-31T09:00:00Z");
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 2, "none older than 30 days");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Only_New_Turns_Again;

   procedure No_Other_Harness (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Many : Unbounded_String;
   begin
      for I in 1 .. 6 loop
         Append (Many, Says ("zebra crossing"));
      end loop;
      Learn (W, "1", "zebra");
      --  The transcript has the shape of Claude Code, so that it could be
      --  read if somebody tried; the one of Codex has its own.
      Record_Session (W, "s1", To_String (Many));
      Record_Session
        (W, "s2",
         "{""type"":""event_msg"",""payload"":{""type"":""user_message"","
         & """message"":""giraffe zebra""}}" & LF,
         Codex);
      Assert (Sleep (W, Opencode).State = Done, "OpenCode");
      Assert
        (Asked (W.Model, Replay) = 0
         and then Asked (W.Model, Narrow) = 1,
         "only the cue is asked about");
      for Prompt of W.Model.Prompts loop
         Assert
           (not Has (To_String (Prompt), "crossing")
            and then not Has (To_String (Prompt), "giraffe"),
            "no turn of another harness: " & To_String (Prompt));
      end loop;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end No_Other_Harness;

   procedure An_Answer_That_Is_No_JSON (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Record_Session (W, "s1", A_Session);
      Put_Note (W, "a.md", "Text.", "2026-01-31T12:00:00Z");
      W.Model.Says (Replay).Append (+"There is nothing.");
      W.Model.Says (Condense).Append (+"There is nothing.");
      Sleep_Well (W);
      Assert (Count (W, Entries.Fragment_Made) = 0, "no fragment");
      Sleep_Well (W);
      Assert (Natural (W.Model.Prompts.Length) = 2, "and not asked again");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end An_Answer_That_Is_No_JSON;

   procedure The_Budget (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      for Id of Core.Text_Lists.Vector'[+"s1", +"s2", +"s3"] loop
         Record_Session (W, To_String (Id), A_Session);
      end loop;
      W.Set.Sleep_Tokens := 10_000;
      W.Model.Tokens := 3_000;
      Sleep_Well (W);
      Assert
        (Asked (W.Model, Replay) = 1,
         "a second would go over half of it:"
         & Asked (W.Model, Replay)'Image);
      Assert
        (Recorded (W, Entries.Replayed).First_Element.Episode = "s3",
         "the newest first");
      Assert
        (Recorded (W, Entries.Asked).First_Element.Cost = 3_000,
         "what it used");

      Assert (Sleep (W, Codex).State = Done, "another run that day");
      W.Clock.Now := +"2026-02-01T20:00:00Z";
      W.Set.Sleep_Tokens := 4_000;
      Sleep_Well (W);
      Assert
        (Asked (W.Model, Replay) = 1, "has only what the first one left");

      W.Clock.Now := +"2026-02-02T10:00:00Z";
      W.Set.Sleep_Tokens := 10_000;
      Sleep_Well (W);
      Assert
        (Recorded (W, Entries.Replayed).Last_Element.Episode = "s2",
         "the next day it goes on");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end The_Budget;

   procedure One_Run_At_A_Time (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Assert (Sleep (W).State = Failed, "there is no brain yet");
      Assert
        (not Ada.Directories.Exists (Root (W)), "and none is made");
      Record_Session (W, "s1", A_Session);
      Ada.Directories.Create_Path (Store.Sleep_Lock (Root (W)));
      Assert (Sleep (W).State = Held, "another run is at work");
      Assert
        (W.Model.Prompts.Is_Empty and then Count (W, Entries.Slept) = 0,
         "so nothing is done");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end One_Run_At_A_Time;

   procedure A_Model_That_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      for Id of Core.Text_Lists.Vector'[+"s1", +"s2", +"s3"] loop
         Record_Session (W, To_String (Id), A_Session);
      end loop;
      W.Model.Broken := True;
      declare
         Ended : constant Outcome := Sleep (W);
      begin
         Assert
           (Ended.State = Failed and then Ended.Problem = "claude: no",
            "it says why");
      end;
      Assert (Natural (W.Model.Prompts.Length) = 2, "two failures end it");
      Assert (Count (W, Entries.Slept) = 1, "and it counts for the day");
      Assert (Count (W, Entries.Replayed) = 0, "nothing was replayed");
      W.Model.Quota := True;
      Assert (Sleep (W).State = Failed, "a quota");
      Assert (Natural (W.Model.Prompts.Length) = 3, "ends it at once");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Model_That_Fails;

   function Of_Note (Text, Cue : String) return String is
     ("{""text"":""" & Text & """,""cues"":[[""" & Cue & """]]}");

   procedure Notes_Become_Fragments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W         : World;
      Old, Kept : Unbounded_String;
   begin
      Record_Session (W, "s1", "");
      Put_Note (W, "never.md", "Old.", "2025-01-01T00:00:00Z");
      Put_Note (W, "used.md", "Used.", "2025-01-01T00:00:00Z");
      Put_Note (W, "new.md", "New.", "2026-01-31T12:00:00Z");
      Learn (W, "hand", "gradle", Source => "new.md");
      Add (W, (Kind => Entries.Used, Target => +"used.md", others => <>));
      W.Model.Says (Condense).Append (+"{""fragments"":[]}");
      W.Model.Says (Condense).Append
        (+("{""fragments"":["
           & Of_Note ("The daemon keeps the cache warm.", "daemon") & ","
           & Of_Note ("Delete locks after a crash.", "locks") & "]}"));
      Sleep_Well (W);
      Assert
        (Natural (W.Model.Prompts.Length) = 2
         and then Has (To_String (W.Model.Prompts (1)), "Used.")
         and then Has (To_String (W.Model.Prompts (2)), "New."),
         "a used note, then a changed one, and no other");
      Assert (Base_Of (W).Fragments.Contains ("f-hand"), "one by hand");
      for F of Base_Of (W).Fragments loop
         if Has (To_String (F.Text), "daemon") then
            Kept := F.Id;
            Assert
              (F.Source = "new.md" and then F.Title = "Title of new.md"
               and then F.Topic = "wd",
               "where it comes from");
         elsif Has (To_String (F.Text), "locks") then
            Old := F.Id;
         end if;
      end loop;
      Sleep_Well (W);
      Assert (Natural (W.Model.Prompts.Length) = 2, "not a second time");

      W.Clock.Now := +"2026-02-02T10:00:00Z";
      Put_Note (W, "new.md", "Newer.", "2026-02-01T12:00:00Z");
      W.Model.Says (Condense).Append
        (+("{""fragments"":["
           & Of_Note ("The daemon keeps the cache for an hour.", "daemon")
           & "]}"));
      Sleep_Well (W);
      declare
         B : constant Base.Base := Base_Of (W);
      begin
         Assert
           (Has
              (To_String (B.Fragments (To_String (Kept)).Text), "an hour"),
            "a new version keeps the id");
         Assert
           (not B.Fragments.Contains (To_String (Old)),
            "what the note no longer says goes");
         Assert
           (B.Fragments.Contains ("f-hand"), "what a person made stays");
      end;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Notes_Become_Fragments;

   procedure A_Note_Is_Read_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Base.Count_Maps.Map;
      use type Lists.Place_Vectors.Vector;

      W : World;

      Daemon : constant String :=
        Of_Note ("The daemon keeps the cache warm.", "daemon");
      Locks  : constant String :=
        Of_Note ("Delete locks after a reboot.", "locks");
      By_Hand : constant String := Of_Note ("Text of hand", "gradle");

      --  The note changed on Day, and the model answers with Answer.
      procedure Read_Again (Day, Answer : String) is
      begin
         W.Clock.Now := +(Day & "T10:00:00Z");
         Put_Note (W, "new.md", "Text of " & Day, Day & "T09:00:00Z");
         W.Model.Says (Condense).Append (+Answer);
         Sleep_Well (W);
      end Read_Again;

      function Of_All (List : String) return String is
        ("{""fragments"":[" & List & "]}");

      function Id_Of (Part : String) return String is
      begin
         for F of Base_Of (W).Fragments loop
            if Has (To_String (F.Text), Part) then
               return To_String (F.Id);
            end if;
         end loop;
         return "";
      end Id_Of;

      function Made (Id : String) return String is
        (To_String (Base_Of (W).Pasts (Id).Made));
   begin
      Record_Session (W, "s1", "");
      Learn (W, "hand", "gradle", Source => "new.md");
      Read_Again
        ("2026-02-01",
         Of_All
           (Daemon & "," & Of_Note ("Delete locks after a crash.", "locks")));
      declare
         Own     : constant String := Id_Of ("daemon");
         Version : constant String := Id_Of ("locks");
         Before  : Base.Base;
         Hidden  : Fragments.Fragment;
      begin
         Before := Base_Of (W);
         Hidden := Before.Fragments (Version);
         Hidden.Is_Private := True;
         Add
           (W,
            (Kind => Entries.Fragment_Made, Made => Hidden, others => <>));
         Add
           (W,
            (Kind       => Entries.Fired,
             Episode    => +"s1",
             Target     => +Own,
             Trigger_Id =>
               Base_Of (W).Fragments (Own).Triggers.First_Element.Id,
             others     => <>));
         Read_Again ("2026-02-02", Of_All (Daemon & "," & Locks));
         Assert (Id_Of ("reboot") = Version, "a new version keeps the id");
         Before := Base_Of (W);
         Assert
           (Before.Fragments (Version).Is_Private
            and then not Before.Fragments (Own).Is_Private,
            "a new version of a private one is private, the others are open");
         Assert (not Before.Counts.Is_Empty, "a trigger that counted");

         Read_Again
           ("2026-02-03", Of_All (Daemon & "," & Locks & "," & By_Hand));
         Assert
           (Made (Own) = "2026-02-03T10:00:00Z",
            "under its own id: " & Made (Own));
         Assert
           (Made (Version) = "2026-02-03T10:00:00Z",
            "as a new version: " & Made (Version));
         Assert
           (Made ("f-hand") = "2026-02-03T10:00:00Z",
            "one by hand: " & Made ("f-hand"));
         Assert (Base_Of (W).Counts = Before.Counts, "the counts stay");
         Assert
           (Lists.Places (Base_Of (W).List) = Lists.Places (Before.List),
            "the places stay");

         Read_Again ("2026-02-04", "There is nothing.");
         Assert
           (Made (Own) = "2026-02-03T10:00:00Z"
            and then Made (Version) = "2026-02-03T10:00:00Z",
            "an answer that cannot be read confirms nothing");

         Read_Again ("2026-02-05", Of_All (Daemon));
         Assert
           (not Base_Of (W).Fragments.Contains (Version),
            "what the note no longer says goes");
         Assert
           (Base_Of (W).Fragments.Contains ("f-hand"),
            "what a person made stays, also after it was confirmed");

         Learn (W, "other", "daemon");
         Add
           (W,
            (Kind   => Entries.Joined,
             Target => +Own,
             Other  => +"f-other",
             others => <>));
         Read_Again ("2026-02-06", Of_All (Locks));
         Assert
           (Base_Of (W).Fragments.Contains (Own),
            "one that something a person made went into stays too");
      end;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Note_Is_Read_Again;

   procedure A_Note_A_Nap_Took_In (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
      F : Fragments.Fragment;

      procedure Use_Note is
      begin
         Add
           (W, (Kind => Entries.Used, Target => +"new.md", others => <>));
      end Use_Note;
   begin
      Record_Session (W, "s1", "");
      Put_Note (W, "new.md", "It is warm.", "2025-01-01T00:00:00Z");
      F.Id     := +"f-taken";
      F.Text   := +"It is warm.";
      F.Source := +"new.md";
      Add (W, (Kind => Entries.Taken_In, Made => F, others => <>));
      Use_Note;
      W.Model.Says (Condense).Append
        (+("{""fragments"":["
           & Of_Note ("Delete locks after a crash.", "locks") & "]}"));
      Sleep_Well (W);
      Assert (Asked (W.Model, Condense) = 1, "it is condensed all the same");
      Assert
        (Base_Of (W).Fragments.Contains ("f-taken")
         and then Natural (Base_Of (W).Fragments.Length) = 2,
         "the fragment of the nap stays beside the new one");

      Use_Note;
      Sleep_Well (W);
      Assert (Asked (W.Model, Condense) = 1, "its own fragment is there");
      for Known of Base_Of (W).Fragments loop
         if Known.Id /= "f-taken" then
            Add
              (W,
               (Kind => Entries.Retired, Target => Known.Id, others => <>));
         end if;
      end loop;
      Use_Note;
      Sleep_Well (W);
      Assert
        (Asked (W.Model, Condense) = 2,
         "condensed again when only that of the nap is left");
      Assert
        (Base_Of (W).Fragments.Contains ("f-taken"), "which is not retired");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Note_A_Nap_Took_In;

   procedure A_Note_With_A_Forgotten_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Changed is when the note changed before its fragment was made.
      procedure Check (Changed : String) is
         W : World;

         procedure Use_Note is
         begin
            Add
              (W, (Kind => Entries.Used, Target => +"new.md", others => <>));
         end Use_Note;
      begin
         Record_Session (W, "s1", "");
         Put_Note (W, "new.md", "Old.", Changed);
         Use_Note;
         W.Model.Says (Condense).Append
           (+("{""fragments"":["
              & Of_Note ("Delete locks after a crash.", "locks") & "]}"));
         Sleep_Well (W);
         Assert (Asked (W.Model, Condense) = 1, "condensed: " & Changed);
         Add
           (W,
            (Kind    => Entries.Forgotten,
             At_Time => +"2026-02-01T11:00:00Z",
             Target  => Base_Of (W).Fragments.First_Element.Id,
             Other   => +"new.md",
             others  => <>));
         Use_Note;
         W.Clock.Now := +"2026-02-02T10:00:00Z";
         Sleep_Well (W);
         Assert (Base_Of (W).Fragments.Is_Empty, "forgotten: " & Changed);
         Assert
           (Asked (W.Model, Condense) = 1, "not condensed again: " & Changed);

         Put_Note (W, "new.md", "New.", "2026-02-02T12:00:00Z");
         W.Clock.Now := +"2026-02-03T10:00:00Z";
         Sleep_Well (W);
         Assert
           (Asked (W.Model, Condense) = 2, "once it changed: " & Changed);
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check ("2025-01-01T00:00:00Z");
      --  After the run read it, so that the change alone would have it read
      --  again.
      Check ("2026-02-01T10:30:00Z");
   end A_Note_With_A_Forgotten_One;

   procedure Triggers_Are_Tested (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Many : Unbounded_String;
      Before : Natural;
   begin
      for I in 1 .. 6 loop
         Append (Many, Says ("git status please"));
      end loop;
      --  Tested by the last run. That it never helped is a matter of the
      --  light sleep.
      Learn (W, "old", "git");
      for I in 1 .. 10 loop
         Add
           (W,
            (Kind       => Entries.Fired,
             Episode    => +"s0",
             Target     => +"f-old",
             Trigger_Id => +"t-old",
             others     => <>));
      end loop;
      Add
        (W,
         (Kind => Entries.Slept, Origin => Origin_Of (Claude), others => <>));
      Record_Session (W, "s1", To_String (Many));
      Learn (W, "broad", "git");
      Learn (W, "worse", "status");
      Learn (W, "common", "please with");
      Learn (W, "empty", "with");
      Learn (W, "pinned", "git status");
      Learn (W, "good", "worktree");
      Add (W, (Kind => Entries.Pinned, Target => +"f-pinned", others => <>));
      --  In the order of the ids: broad, common, worse.
      W.Model.Says (Narrow).Append (+"{""cue"":[""git"",""rebase""]}");
      W.Model.Says (Narrow).Append (+"{""cue"":[""please""]}");
      W.Model.Says (Narrow).Append (+"no idea");
      Learn (W, "common", "please");
      Sleep_Well (W);
      declare
         B : constant Base.Base := Base_Of (W);

         function Triggers (Name : String) return Natural is
           (Natural (B.Fragments ("f-" & Name).Triggers.Length));
      begin
         Assert
           (Triggers ("broad") = 1
            and then
              B.Fragments ("f-broad").Triggers (1).Terms.Contains (+"rebase"),
            "a narrower cue takes its place");
         Assert (Triggers ("common") = 0, "no narrower one, dropped");
         Assert (Triggers ("worse") = 0, "no answer that helps, dropped");
         Assert (Triggers ("empty") = 0, "only common words, dropped");
         Assert (Triggers ("pinned") = 1, "a pinned one is left alone");
         Assert (Triggers ("good") = 1, "one that did not fire stays");
         Assert (Triggers ("old") = 1, "one that is not new is left alone");
      end;
      Before := Asked (W.Model, Narrow);
      Assert (Before = 3, "asked once for each:" & Before'Image);
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Triggers_Are_Tested;

   procedure Empty_Sessions_Take_No_Place (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Many : Unbounded_String;
   begin
      for I in 1 .. 6 loop
         Append (Many, Says ("git status please"));
      end loop;
      Record_Session (W, "s1", To_String (Many));
      --  Newer ones than that, as many as are tested, that left nothing: a
      --  program asked the harness only about itself.
      for I in 1 .. 100 loop
         Add
           (W,
            (Kind    => Entries.Episode_Began,
             At_Time => +"2026-01-31T09:45:00Z",
             Origin  => Origin_Of (Claude),
             Episode => +("e" & Core.Decimal_Image.Image (I)),
             Trace   => +Path (W.Dir, "gone.jsonl"),
             others  => <>));
      end loop;
      Learn (W, "broad", "git");
      W.Model.Says (Narrow).Append (+"no idea");
      Sleep_Well (W);
      Assert
        (Base_Of (W).Fragments ("f-broad").Triggers.Is_Empty,
         "the cue was tried on the session behind the empty ones");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Empty_Sessions_Take_No_Place;

   procedure Triggers_Of_A_Joined_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Many : Unbounded_String;

      procedure Join (Name : String) is
      begin
         Add
           (W,
            (Kind   => Entries.Joined,
             Target => +"f-into",
             Other  => +("f-" & Name),
             others => <>));
      end Join;
   begin
      for I in 1 .. 6 loop
         Append (Many, Says ("git status please"));
      end loop;
      Learn (W, "tested", "please");
      Learn (W, "into", "worktree");
      Add
        (W,
         (Kind => Entries.Slept, Origin => Origin_Of (Claude), others => <>));
      Record_Session (W, "s1", To_String (Many));
      Learn (W, "new", "git");
      declare
         Later : Fragments.Trigger;
      begin
         Later.Id := +"t-later";
         Later.Terms.Append (+"status");
         Add
           (W,
            (Kind        => Entries.Trigger_Set,
             Target      => +"f-new",
             New_Trigger => Later,
             others      => <>));
      end;
      Join ("tested");
      Join ("new");
      Assert
        (Natural (Base_Of (W).Fragments ("f-into").Triggers.Length) = 4,
         "it has the triggers of all three");
      Sleep_Well (W);
      declare
         B    : constant Base.Base := Base_Of (W);
         Left : Core.Text_Lists.Set;
      begin
         for Trigger of B.Fragments ("f-into").Triggers loop
            Left.Include (To_String (Trigger.Terms.First_Element));
         end loop;
         Assert (not Left.Contains ("git"), "the one it was made with goes");
         Assert (not Left.Contains ("status"), "the one it got later too");
         Assert (Left.Contains ("please"), "a tested one is left alone");
         Assert (Left.Contains ("worktree"), "and so is its own");
      end;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Triggers_Of_A_Joined_One;

   --  A fragment about the cache of the daemon, which every one of them has
   --  in common.
   procedure Learn_Tested
     (W                     : World;
      Name, Version, Tested : String;
      Foreign               : Boolean := False)
   is
      F : Fragments.Fragment;
   begin
      F.Id := +("f-" & Name);
      F.Text := +("The daemon cache lasts " & Name);
      F.Topic := +"wd";
      F.Source := +(Name & ".md");
      F.Title := +("Note " & Name);
      F.Version := +Version;
      F.Tested := +Tested;
      F.Foreign := Foreign;
      Add (W, (Kind => Entries.Fragment_Made, Made => F, others => <>));
   end Learn_Tested;

   --  A brain with the two fragments `old` and `new`, which the model says
   --  contradict each other.
   procedure Contradict
     (W           : in out World;
      New_Version : String;
      Foreign     : Boolean := False;
      Pinned      : Boolean := False) is
   begin
      Put_Note (W, "old.md", "Old.", "2025-01-01T00:00:00Z");
      Put_Note (W, "new.md", "New.", "2025-01-01T00:00:00Z");
      Learn_Tested (W, "old", "9.1", "2026-01-01");
      Learn_Tested (W, "new", New_Version, "2026-01-20", Foreign);
      if Pinned then
         Add (W, (Kind => Entries.Pinned, Target => +"f-old", others => <>));
      end if;
      W.Model.Says (Compare).Append (+"{""contradictions"":[1]}");
      Sleep_Well (W);
      Assert (Asked (W.Model, Compare) = 1, "one question");
   end Contradict;

   function Report_Of (W : World; Date : String) return String is
     (Adapters.File_Bytes.Read
        (Store.Report_Path (Root (W), Date), 1_000_000));

   procedure The_Later_Test_Wins (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Contradict (W, New_Version => "9.1");
      declare
         B : constant Base.Base := Base_Of (W);
      begin
         Assert
           (not B.Fragments.Contains ("f-old")
            and then B.Fragments.Contains ("f-new"),
            "the one tested later stays");
         Assert (B.Open.Is_Empty, "nothing for a person to decide");
      end;
      Assert
        (Recorded (W, Entries.Retired).First_Element.Other = "f-new",
         "what took its place");
      Assert
        (Has (Report_Of (W, "2026-02-01"), "old.md ""Note old"" gave"),
         "its note needs a correction: " & Report_Of (W, "2026-02-01"));
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end The_Later_Test_Wins;

   procedure A_Person_Decides (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (What            : String;
         Version         : String;
         Foreign, Pinned : Boolean := False)
      is
         W : World;
      begin
         Contradict (W, Version, Foreign, Pinned);
         Assert
           (Natural (Base_Of (W).Open.Length) = 1
            and then Count (W, Entries.Retired) = 0,
            What);
         Sleep_Well (W);
         Assert (Asked (W.Model, Compare) = 1, "not compared again");

         Learn_Tested (W, "new", "9.3", "2026-01-21");
         Sleep_Well (W);
         Assert (Asked (W.Model, Compare) = 1, "nor with the same text");
         Learn_Tested (W, "newer", "9.3", "2026-01-21");
         Sleep_Well (W);
         Assert (Asked (W.Model, Compare) = 2, "but with a new one");
         Assert
           (Has
              (To_String (W.Model.Prompts.Last_Element), "Pair 2")
            and then
              not Has (To_String (W.Model.Prompts.Last_Element), "Pair 3"),
            "with each of the two others");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check ("different versions", "9.2");
      Check ("no version", "");
      Check ("only the winner is foreign", "9.1", Foreign => True);
      Check ("the loser is pinned", "9.1", Pinned => True);
   end A_Person_Decides;

   --  A brain whose first run dreamt the guess that is returned.
   procedure Dream_Once (W : in out World; Id : out Unbounded_String) is
   begin
      for Name of
        Core.Text_Lists.Vector'[+"api/a.md", +"api/b.md", +"chat/c.md"]
      loop
         Put_Note
           (W, To_String (Name), "Text of " & To_String (Name),
            "2025-01-01T00:00:00Z");
         Learn (W, To_String (Name), "word", Source => To_String (Name));
      end loop;
      --  The names of the notes are known only after a nap.
      Sleep_Well (W);
      Assert (Asked (W.Model, Dream) = 0, "no dream without notes");
      W.Clock.Now := +"2026-02-02T10:00:00Z";
      W.Model.Says (Dream).Append
        (+("{""fragments"":[{""text"":""Finding nothing is not proof."","
           & """cues"":[[""nothing"",""found""]],""version"":""1""}]}"));
      Sleep_Well (W);
      declare
         F : constant Fragments.Fragment :=
           Recorded (W, Entries.Fragment_Made).Last_Element.Made;
         P : constant String := To_String (W.Model.Prompts.Last_Element);
      begin
         Assert
           (F.Guess and then F.Text = "Finding nothing is not proof."
            and then F.Version = "",
            "a guess");
         Assert
           (Has (To_String (F.Source), ".md") and then F.Topic = General,
            "its source is a note, and its project that of the fragment");
         Assert
           (Has (P, "Text of api/a.md") and then Has (P, "Text of api/b.md")
            and then Has (P, "Text of chat/c.md"),
            "the texts of the notes: " & P);
         Id := F.Id;
      end;
   end Dream_Once;

   procedure A_Guess_Goes_Unless_Used (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      type Fate is (Nobody_Uses_It, It_Is_Used, It_Is_Pinned);

      procedure Check (What : Fate) is
         W  : World;
         Id : Unbounded_String;
      begin
         Dream_Once (W, Id);
         case What is
            when Nobody_Uses_It =>
               null;

            when It_Is_Used     =>
               Add (W, (Kind => Entries.Used, Target => Id, others => <>));

            when It_Is_Pinned   =>
               Add (W, (Kind => Entries.Pinned, Target => Id, others => <>));
         end case;
         for Day in 3 .. 4 loop
            W.Clock.Now :=
              +("2026-02-0" & Character'Val (48 + Day) & "T10:00:00Z");
            Sleep_Well (W);
            Assert
              (Base_Of (W).Fragments.Contains (To_String (Id)),
               What'Image & " still there on day" & Day'Image);
         end loop;
         W.Clock.Now := +"2026-02-05T10:00:00Z";
         Sleep_Well (W);
         Assert
           (Base_Of (W).Fragments.Contains (To_String (Id))
            = (What /= Nobody_Uses_It),
            What'Image & " after the third run");
         Assert
           (Has (Report_Of (W, "2026-02-05"), "The guess")
            = (What = Nobody_Uses_It),
            "the report says so");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      for What in Fate loop
         Check (What);
      end loop;
   end A_Guess_Goes_Unless_Used;

   procedure The_Report (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      for I in 1 .. 5 loop
         Record_Session
           (W, "s" & Character'Val (48 + I),
            Runs ("hurl login.hurl", "401", Failed => True));
      end loop;
      Learn (W, "login", "hurl", Source => "login.md");
      Learn (W, "wrong", "zebra", Source => "zebra.md");
      Learn (W, "right", "zebra");
      Add
        (W, (Kind => Entries.Gap, Query => +"where is it", others => <>));
      Add
        (W,
         (Kind   => Entries.Retired,
          Target => +"f-wrong",
          Other  => +"f-right",
          others => <>));
      W.Model.Says (Replay).Append (+A_Lesson);
      W.Set.Sleep_Tokens := 4_000;
      W.Model.Tokens := 1_900;
      Sleep_Well (W);
      declare
         Text : constant String := Report_Of (W, "2026-02-01");
      begin
         Assert (Has (Text, "- ""where is it"""), "a gap: " & Text);
         Assert
           (Has (Text, """Text of wrong"", which is wrong by now: "
                 & """Text of right"""),
            "a correction by hand: " & Text);
         Assert
           (Has (Text, "Commands with ""hurl"" failed in 5 episodes"),
            "a frequent mistake: " & Text);
         Assert
           (Has (Text, "cost 1900 tokens of the 4000"), "its use: " & Text);
         Assert
           (Has (Text, "next time: 4 episodes"), "what is left: " & Text);
         Assert
           (Recorded (W, Entries.Slept).First_Element.Text
            = Store.Report_Path (Root (W), "2026-02-01"),
            "the record names it");
      end;
      Assert (Sleep (W, Codex).State = Done, "a second run that day");
      declare
         Text : constant String := Report_Of (W, "2026-02-01");
         Next : constant Natural :=
           Ada.Strings.Fixed.Index (Text, ", with codex");
      begin
         Assert
           (Has (Text, ", with claude") and then Next > 0,
            "both are in the file");
         Assert
           (not Has (Text (Next .. Text'Last), "where is it"),
            "a gap is reported once");
      end;
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end The_Report;

   ---------------------------------------------------------------------------
   --  Experience
   ---------------------------------------------------------------------------

   function Memory (Matter, Text : String) return String is
     ("{""matter"":""" & Matter & """,""text"":""" & Text
      & """,""kind"":""happened""}");

   function Memories (Items : String; Stand : String := "") return String is
     ("{""memories"":[" & Items & "],""stand"":""" & Stand & """}");

   --  Writes an experience of the session "other" of Codex in Topic;
   --  without a Matter it is the stand.
   procedure Remember
     (W                     : World;
      Matter, Text, At_Time : String;
      Id                    : out Unbounded_String;
      Topic                 : String := "wd")
   is
      E   : Experiences.Experience;
      T   : Fragments.Trigger;
      Why : Unbounded_String;
   begin
      if Matter = "" then
         E.Kind := Experiences.Stand;
      else
         T.Terms.Append (+Matter);
         E.What.Title := +Matter;
         E.What.Triggers.Append (T);
      end if;
      E.What.Text := +Text;
      E.What.Topic := +Topic;
      E.What.Source := +"episode codex:other";
      E.Made := +At_Time;
      E.Changed := +At_Time;
      Store.Remember (Root (W), E, "", W.Set, Id, Why);
      Assert (Why = "", To_String (Why));
   end Remember;

   --  The experience of W with Text, which has to be there once.
   function Remembered (W : World; Text : String)
      return Experiences.Experience
   is
      Result : Experiences.Maybe_Experience;
   begin
      for E of Base_Of (W).Experiences loop
         if E.What.Text = Text then
            Assert (not Result.Found, "once: " & Text);
            Result := (Found => True, Value => E);
         end if;
      end loop;
      Assert (Result.Found, "remembered: " & Text);
      return Result.Value;
   end Remembered;

   function Number (W : World) return Natural is
     (Natural (Base_Of (W).Experiences.Length));

   procedure A_Session_That_Wrote_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Experiences.Experience_Kind;
      W   : World;
      Why : Unbounded_String;
   begin
      W.Set.Experience_Episode := 2;
      Record_Session (W, "s1", A_Session);
      W.Model.Says (Replay).Append
        (+Memories
            (Memory ("lexer", "First.") & "," & Memory ("parser", "Old.")
             & "," & Memory ("grammar", "Third.") & ","
             & Memory ("Parser", "New."),
             "Half done."));
      Sleep_Well (W);
      declare
         E : constant Experiences.Experience := Remembered (W, "New.");
         S : constant Experiences.Experience :=
           Remembered (W, "Half done.");
      begin
         Assert
           (E.Changed = "2026-01-31T09:30:00Z" and then E.Made = E.Changed
            and then E.Days.Contains ("2026-01-31"),
            "of the day of the session: " & To_String (E.Changed));
         Assert
           (E.What.Source = "episode claude:s1" and then E.What.Topic = "wd"
            and then not E.What.Is_Private
            and then E.What.Title = "Parser",
            "its source, project and matter");
         Assert
           (S.Kind = Experiences.Stand and then S.Changed = E.Changed,
            "the stand");
         Assert
           (Remembered (W, "Third.").Kind = Experiences.Happened
            and then Number (W) = 3,
            "the last two, one for each matter, and the stand");
         Assert
           (Has
              (Report_Of (W, "2026-02-01"),
               "A memory of 2026-01-31, about wd (" & To_String (E.What.Id)
               & ", from episode claude:s1)."),
            "the report: " & Report_Of (W, "2026-02-01"));

         --  What the person deletes is gone from the reports too.
         Store.Forget
           (Root (W), To_String (E.What.Id), "2026-02-01T10:00:00Z", Why);
         Assert (Why = "", "forgotten: " & To_String (Why));
         Assert
           (not Has (Report_Of (W, "2026-02-01"), "New.")
            and then not Has (Report_Of (W, "2026-02-01"), "Parser")
            and then not Has (Report_Of (W, "2026-02-01"), "Half done."),
            "no text: " & Report_Of (W, "2026-02-01"));
      end;

      Adapters.File_Bytes.Write
        (Path (W.Dir, "s1.jsonl"), A_Session & Says ("And the lexer"));
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 2, "its new turns are replayed");
      Assert
        (not Has (To_String (W.Model.Prompts.Last_Element), """memories"""),
         "but now it has some, so it is not asked again");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Session_That_Wrote_None;

   procedure A_Session_That_Wrote_Some (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Off : Boolean) is
         W : World;
      begin
         Record_Session (W, "s1", A_Session);
         if Off then
            W.Set.Experience := False;
         else
            --  Only the entry is there: the experience was deleted.
            Add
              (W,
               (Kind    => Entries.Remembered,
                Origin  => +"claude",
                Episode => +"s1",
                Target  => +"e-1",
                others  => <>));
         end if;
         W.Model.Says (Replay).Append
           (+Memories (Memory ("parser", "New."), "Half done."));
         Sleep_Well (W);
         Assert
           (not Has (To_String (W.Model.Prompts (1)), """memories"""),
            "it is not asked");
         W.Set.Experience := True;
         Assert (Number (W) = 0, "and what comes anyway is not taken");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check (Off => False);
      Check (Off => True);
   end A_Session_That_Wrote_Some;

   procedure Nothing_Newer_Is_Replaced (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W      : World;
      Ignore : Unbounded_String;
   begin
      Record_Session (W, "s1", A_Session);
      Remember (W, "", "Newer stand.", "2026-01-31T12:00:00Z", Ignore);
      Remember (W, "parser", "Newer.", "2026-02-01T08:00:00Z", Ignore);
      W.Model.Says (Replay).Append
        (+Memories (Memory ("parser", "Older."), "Older stand."));
      Sleep_Well (W);
      Assert
        (not Has (To_String (W.Model.Prompts (1)), "Newer stand."),
         "one from later is nothing to carry on");
      Assert
        (Remembered (W, "Newer stand.").What.Source = "episode codex:other"
         and then Number (W) = 2,
         "both stay");
      Assert
        (Remembered (W, "Newer.").Days.Contains ("2026-01-31"),
         "the older day counts");
      Assert
        (Has (Report_Of (W, "2026-02-01"), "Nothing was remembered."),
         "and nothing is reported");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Nothing_Newer_Is_Replaced;

   procedure An_Older_Stand_Is_Carried_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W      : World;
      Ignore : Unbounded_String;
   begin
      Record_Session (W, "s1", A_Session);
      Remember (W, "", "Older stand.", "2026-01-30T12:00:00Z", Ignore);
      W.Model.Says (Replay).Append (+Memories ("", "Newer stand."));
      Sleep_Well (W);
      Assert
        (Has (To_String (W.Model.Prompts (1)), "Older stand."),
         "the model sees it, also from another harness");
      Assert
        (Remembered (W, "Newer stand.").What.Source = "episode claude:s1"
         and then Number (W) = 1,
         "and what it says takes its place");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end An_Older_Stand_Is_Carried_On;

   procedure A_Stand_A_Run_Wrote (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Experiences.Experience_Kind;

      --  After a run in the background that read the first Steps of the four.
      procedure Check (Steps : Positive; Stand : String) is
         W      : World;
         Ignore : Unbounded_String;
      begin
         Record_Session (W, "s1", A_Session);
         Remember (W, "", "Of the run.", "2026-01-31T09:29:00Z", Ignore);
         Add
           (W,
            (Kind    => Entries.Stand_Read,
             Origin  => +"claude",
             Episode => +"s1",
             Topic   => +"wd",
             Count   => Steps,
             others  => <>));
         W.Model.Says (Replay).Append
           (+Memories (Memory ("parser", "New."), "Of the sleep."));
         Sleep_Well (W);
         Assert
           (Has (To_String (W.Model.Prompts (1)), "Of the run."),
            "the model sees the stand");
         Assert
           (Remembered (W, "New.").What.Source = "episode claude:s1",
            "the session gets its other experience");
         Assert
           (Remembered (W, Stand).Kind = Experiences.Stand
            and then Number (W) = 2,
            "the stand after" & Steps'Image & " steps");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check (4, "Of the run.");
      Check (2, "Of the sleep.");
   end A_Stand_A_Run_Wrote;

   procedure An_Experience_Acted_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W  : World;
      Id : Unbounded_String;
   begin
      Record_Session (W, "s1", A_Session);
      Remember (W, "parser", "It waits.", "2026-01-30T12:00:00Z", Id);
      Add
        (W,
         (Kind    => Entries.Fired,
          Origin  => +"claude",
          Episode => +"s1",
          Target  => Id,
          others  => <>));
      W.Model.Says (Replay).Append
        (+("{""used"":[""" & To_String (Id) & """]}"));
      Sleep_Well (W);
      Assert
        (Has
           (To_String (W.Model.Prompts (1)),
            "- " & To_String (Id) & " parser: It waits."),
         "it is among what the session was shown");
      Assert
        (Base_Of (W).Acts (To_String (Id)).First_Element.Episode
         = "episode claude:s1",
         "a use by that session");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end An_Experience_Acted_On;

   procedure Cut_Off_By_The_Budget (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Text : Unbounded_String;
   begin
      for I in 1 .. 40 loop
         Append (Text, Says ([1 .. 2_000 => 'x']));
      end loop;
      Record_Session (W, "s1", To_String (Text));
      W.Set.Sleep_Tokens := 50_000;
      W.Model.Tokens := 20_000;
      W.Model.Says (Replay).Append
        (+Memories (Memory ("parser", "So far."), "Half done."));
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 1, "only the first part");
      Assert
        (Remembered (W, "So far.").What.Title = "parser"
         and then Number (W) = 2,
         "what was found up to there is kept");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Cut_Off_By_The_Budget;

   type Ids is array (Positive range <>) of Unbounded_String;

   --  Three experiences of Topic, the first on January 2x with First as
   --  the x, each of the others a day after the one before.
   procedure Remember_Three
     (W       : World;
      Id      : out Ids;
      First   : Positive := 7;
      Topic   : String := "wd") is
   begin
      for I in 1 .. 3 loop
         Remember
           (W, "matter" & Character'Val (48 + I),
            "The cache is stale, " & Topic & Character'Val (48 + I),
            "2026-01-2" & Character'Val (47 + First + I) & "T12:00:00Z",
            Id (I), Topic);
      end loop;
   end Remember_Three;

   function Is_Marked (W : World; Id : Unbounded_String) return Boolean is
     (Base_Of (W).Experiences (To_String (Id)).Marked /= "");

   procedure The_Same_On_Three_Days (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W  : World;
      Id : Ids (1 .. 3);
   begin
      Remember_Three (W, Id);
      W.Model.Says (Same).Append (+"{""same"":[[3,1,2]]}");
      Sleep_Well (W);
      Assert
        (Has
           (To_String (W.Model.Prompts (1)),
            "[1] 2026-01-29, about wd, matter3: The cache"),
         "the newest first: " & To_String (W.Model.Prompts (1)));
      Assert
        (Is_Marked (W, Id (3)) and then not Is_Marked (W, Id (1))
         and then not Is_Marked (W, Id (2)),
         "the last changed one is a candidate");
      Assert
        (Has
           (Report_Of (W, "2026-02-01"),
            "whether " & To_String (Id (3)) & " is a fact by now")
         and then not Has (Report_Of (W, "2026-02-01"), "cache is stale"),
         "the report, without the text: " & Report_Of (W, "2026-02-01"));
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end The_Same_On_Three_Days;

   procedure No_Group (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (What, Answer : String) is
         W         : World;
         Mine      : Ids (1 .. 3);
         Of_Others : Ids (1 .. 3);
      begin
         W.Set.Experience_Episode := 10;
         Remember_Three (W, Mine);
         Remember_Three (W, Of_Others, First => 4, Topic => "other");
         W.Model.Says (Same).Append (+Answer);
         Sleep_Well (W);
         Assert (Asked (W.Model, Same) = 1, "one question for both projects");
         Assert
           ((for all E of Base_Of (W).Experiences => E.Marked = ""), What);
         Assert
           (Has
              (Report_Of (W, "2026-02-01"), "Nothing looks like a fact yet."),
            "nothing to report");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check ("only two days", "{""same"":[[1,2]]}");
      Check ("two projects", "{""same"":[[1,2,4,5]]}");
      Check ("no answer", "nothing");
   end No_Group;

   procedure When_It_Is_Asked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W      : World;
      Id     : Ids (1 .. 3);
      Why    : Unbounded_String;
      Newest : Unbounded_String;
   begin
      W.Set.Experience_Episode := 10;
      Remember (W, "one", "One.", "2026-01-30T12:00:00Z", Newest);
      Remember (W, "two", "Two.", "2026-01-31T12:00:00Z", Newest);
      Remember (W, "", "The stand.", "2026-01-29T12:00:00Z", Newest);
      Sleep_Well (W);
      Assert (Asked (W.Model, Same) = 0, "a stand is not one of three");

      Remember_Three (W, Id);
      W.Set.Experience := False;
      Sleep_Well (W);
      Assert (Asked (W.Model, Same) = 0, "not with the setting off");
      W.Set.Experience := True;
      W.Clock.Now := +"2026-02-02T10:00:00Z";
      Assert (Sleep (W, Codex).State = Done, "a run of another harness");
      Assert
        (Asked (W.Model, Same) = 0, "nothing is new since the last run");

      Remember (W, "news", "New.", "2026-02-02T12:00:00Z", Newest);
      W.Clock.Now := +"2026-02-03T10:00:00Z";
      Sleep_Well (W);
      Assert (Asked (W.Model, Same) = 1, "one of the day of the last run is");

      Store.Unmark
        (Root (W), To_String (Newest), "2026-02-03T11:00:00Z", Why);
      Assert (Why = "", "decided: " & To_String (Why));
      Remember (W, "more", "More.", "2026-02-03T12:00:00Z", Newest);
      W.Clock.Now := +"2026-02-04T10:00:00Z";
      Sleep_Well (W);
      Assert
        (Asked (W.Model, Same) = 2
         and then Has (To_String (W.Model.Prompts.Last_Element), "More.")
         and then
           not Has (To_String (W.Model.Prompts.Last_Element), "New."),
         "one that was decided is not asked about again");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end When_It_Is_Asked;

   --  The light sleep comes first, on the same day, and leaves everything that
   --  the run looks at since the last one.
   procedure After_A_Light_Sleep (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Sleep_Lightly (W : World) is
         use type Light_Sleeps.State;
      begin
         Assert
           (Light_Sleeps.Run (Root (W), To_String (W.Clock.Now), [], W.Set)
              .State
            = Light_Sleeps.Done,
            "a light sleep");
      end Sleep_Lightly;

      procedure Check_Gaps is
         W : World;
      begin
         Add
           (W, (Kind => Entries.Gap, Query => +"where is it", others => <>));
         Sleep_Lightly (W);
         Sleep_Well (W);
         Assert
           (Has (Report_Of (W, "2026-02-01"), "- ""where is it"""),
            "the gap is reported: " & Report_Of (W, "2026-02-01"));
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check_Gaps;

      procedure Check_Guess is
         W  : World;
         Id : Unbounded_String;
      begin
         Dream_Once (W, Id);
         for Day in 3 .. 5 loop
            Assert
              (Base_Of (W).Fragments.Contains (To_String (Id)),
               "the guess is there before day" & Day'Image);
            W.Clock.Now :=
              +("2026-02-0" & Character'Val (48 + Day) & "T10:00:00Z");
            Sleep_Lightly (W);
            Sleep_Well (W);
         end loop;
         Assert
           (not Base_Of (W).Fragments.Contains (To_String (Id)),
            "and goes with the third run");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check_Guess;

      --  A fragment goes into a newer guess that says the same. It is a guess
      --  itself that was used, or a person made it.
      procedure Check_Joined (Is_Guess : Boolean) is
         W    : World;
         Id   : Unbounded_String;
         F    : Fragments.Fragment;
         What : constant String :=
           (if Is_Guess then "a guess" else "a lesson");
      begin
         Dream_Once (W, Id);
         F.Id := +"f-known";
         F.Text := +"finding nothing is not proof";
         F.Guess := Is_Guess;
         Add (W, (Kind => Entries.Fragment_Made, Made => F, others => <>));
         if Is_Guess then
            Add (W, (Kind => Entries.Used, Target => F.Id, others => <>));
         end if;
         Sleep_Lightly (W);
         Assert
           (Recorded (W, Entries.Joined).First_Element.Target = Id
            and then not Base_Of (W).Fragments.Contains ("f-known"),
            What & " goes into the newer guess");
         for Day in 3 .. 5 loop
            W.Clock.Now :=
              +("2026-02-0" & Character'Val (48 + Day) & "T10:00:00Z");
            Sleep_Well (W);
         end loop;
         Assert
           (Base_Of (W).Fragments.Contains (To_String (Id)),
            What & " is still there after three runs");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check_Joined;

      procedure Check_Facts is
         W  : World;
         Id : Ids (1 .. 3);
      begin
         Remember_Three (W, Id);
         Sleep_Lightly (W);
         Sleep_Well (W);
         Assert (Asked (W.Model, Same) = 1, "experiences are looked at");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check_Facts;
   begin
      Check_Gaps;
      Check_Guess;
      Check_Joined (Is_Guess => False);
      Check_Joined (Is_Guess => True);
      Check_Facts;
   end After_A_Light_Sleep;

   ---------------------------------------------------------------------------
   --  The personality
   ---------------------------------------------------------------------------

   A_Trait : constant String := "Names the odd case first.";

   procedure Seed (W : World) is
      Why : Unbounded_String;
   begin
      Store.Seed_Personality
        (Root (W), "Be curious.", "2026-01-01T10:00:00Z", Why);
      Assert (Why = "", "a seed: " & To_String (Why));
   end Seed;

   function Character_Of (W : World) return Personalities.Personality is
     (Personalities.State_Of (Store.Personality_Changes (Root (W))));

   function Newest_Trait (W : World) return Personalities.Trait is
     (Character_Of (W).Traits.First_Element);

   function Newest_Candidate (W : World) return Personalities.Trait is
     (Character_Of (W).Candidates.First_Element);

   --  A line of a transcript of Claude Code with words of the agent.
   function Agent_Says (Text, At_Time : String) return String is
     ("{""type"":""assistant"",""isSidechain"":false,""timestamp"":"""
      & At_Time & """,""message"":{""role"":""assistant"",""content"":"
      & "[{""type"":""text"",""text"":" & Quoted (Text) & "}]}}" & LF);

   --  The same of Codex.
   function Codex_Agent_Says (Text, At_Time : String) return String is
     ("{""timestamp"":""" & At_Time & """,""type"":""event_msg"",""payload"":"
      & "{""type"":""item_completed"",""item"":{""type"":""AgentMessage"","
      & """content"":[{""type"":""text"",""text"":" & Quoted (Text)
      & "}]}}}" & LF);

   --  The session Id with one answer of the agent, on that day of January.
   procedure Record_Answer
     (W       : World;
      Id, Day : String;
      Harness : Harness_Kind := Claude)
   is
      At_Time : constant String := "2026-01-" & Day & "T09:30:00.000Z";
   begin
      Record_Session
        (W, Id,
         (if Harness = Codex then Codex_Agent_Says ("Look here.", At_Time)
          else Agent_Says ("Look here.", At_Time)),
         Harness, "2026-01-" & Day & "T09:00:00Z");
   end Record_Answer;

   --  An answer to the replay question with the trait Text, or that Id.
   function Shows_Trait
     (Text : String; Id : String := ""; Turn : String := "1") return String
   is ("{""traits"":[{""id"":""" & Id & """,""text"":""" & Text
       & """,""turn"":" & Turn & "}]}");

   --  What a session says itself with the command.
   procedure Notice (W : World; Text, Session, At_Time : String) is
      Added : Personalities.Change_Vectors.Vector;
      Why   : Unbounded_String;
   begin
      Store.Notice_Traits
        (Root (W),
         [Personalities.Sighting'
            (Text    => +Text,
             Episode => +Session,
             Shown   => +At_Time,
             others  => <>)],
         At_Time, W.Set, Added, Why);
      Assert (Why = "" and then not Added.Is_Empty, "noticed: " & Text);
   end Notice;

   procedure A_Trait_Enters (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W  : World;
      Id : constant String := Personalities.Id_For (A_Trait);
   begin
      --  The transcripts are there, but nothing of experience is wanted.
      W.Set.Experience := False;
      Record_Answer (W, "s1", "28");
      Seed (W);
      Record_Answer (W, "s2", "29");
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      W.Model.Says (Replay).Append (+Shows_Trait ("", Id));
      Sleep_Well (W);
      Assert
        (Has (To_String (W.Model.Prompts (1)), "The seed: Be curious.")
         and then Has (To_String (W.Model.Prompts (2)), Id & " " & A_Trait),
         "each question knows what the one before it noticed");
      Assert
        (Character_Of (W).Traits.Last_Index = 1
         and then Newest_Candidate (W).Episodes.Last_Index = 2,
         "two sessions are not enough");
      Assert
        (Has
           (Report_Of (W, "2026-02-01"), "The personality did not change."),
         "and give no line");

      Record_Answer (W, "s3", "30");
      W.Clock.Now := +"2026-02-02T10:00:00Z";
      W.Model.Says (Replay).Append (+Shows_Trait ("", Id));
      Sleep_Well (W);
      Assert
        (Character_Of (W).Traits.Last_Index = 2
         and then Newest_Trait (W).Text = A_Trait
         and then Newest_Trait (W).Last_Shown
                  = "2026-01-30T09:30:00Z",
         "the third lets it in, at the time of its turn");
      Assert
        (Has
           (Report_Of (W, "2026-02-02"),
            "- """ & A_Trait & """ is a part of it now. It showed in episode "
            & "claude:s2, episode claude:s1, episode claude:s3."),
         "the report: " & Report_Of (W, "2026-02-02"));
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Trait_Enters;

   procedure Noticed_By_The_Session_Too (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Record_Answer (W, "s1", "28");
      Seed (W);
      Notice (W, A_Trait, "episode claude:s1", "2026-01-28T09:40:00Z");
      Notice (W, A_Trait, "episode claude:s2", "2026-01-29T09:40:00Z");
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      Sleep_Well (W);
      Assert
        (Newest_Candidate (W).Episodes.Last_Index = 2,
         "the same session counts once");

      Record_Answer (W, "s3", "30");
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      Sleep_Well (W);
      Assert
        (Newest_Trait (W).Text = A_Trait,
         "and both ways count together");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Noticed_By_The_Session_Too;

   procedure A_Trait_In_Two_Parts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : World;
      Text : Unbounded_String;
   begin
      for I in 1 .. 40 loop
         Append
           (Text,
            Agent_Says ([1 .. 2_000 => 'x'], "2026-01-31T09:30:00.000Z"));
      end loop;
      Record_Session (W, "s1", To_String (Text));
      Seed (W);
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait, Turn => "40"));
      Sleep_Well (W);
      Assert (Asked (W.Model, Replay) = 2, "two parts");
      Assert
        (Character_Of (W).Candidates.Last_Index = 1
         and then Newest_Candidate (W).Episodes.Last_Index = 1,
         "one session");
      Assert
        (Store.Personality_Changes (Root (W)).Last_Index = 2,
         "noticed once");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Trait_In_Two_Parts;

   procedure Traits_Of_Two_Harnesses (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Record_Answer (W, "s1", "28");
      Record_Answer (W, "s2", "29");
      Record_Answer (W, "s3", "30", Codex);
      Seed (W);
      for I in 1 .. 3 loop
         W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      end loop;
      Sleep_Well (W);
      Assert
        (Asked (W.Model, Replay) = 2
         and then Character_Of (W).Traits.Last_Index = 1,
         "those of Claude Code alone are two");
      Assert (Sleep (W, Codex).State = Done, "the run of Codex");
      Assert
        (Asked (W.Model, Replay) = 3
         and then Newest_Trait (W).Text = A_Trait
         and then Newest_Trait (W).Episodes.Last_Element
                  = "episode codex:s3",
         "with the one of Codex it enters");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Traits_Of_Two_Harnesses;

   procedure No_Traits_Wanted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Seeded : Boolean) is
         W : World;
      begin
         Record_Answer (W, "s1", "28");
         if Seeded then
            Seed (W);
            W.Set.Personality := False;
         end if;
         W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
         Sleep_Well (W);
         Assert
           (not Has (To_String (W.Model.Prompts (1)), """traits"""),
            "it is not asked");
         Assert
           (Store.Personality_Changes (Root (W)).Last_Index
            = (if Seeded then 1 else 0),
            "and what comes anyway is not taken");
         Assert
           (Ada.Directories.Exists (Store.Personality_Path (Root (W)))
            = Seeded,
            "there is no file without a seed");
         Remove (W.Dir);
      exception
         when others =>
            Remove (W.Dir);
            raise;
      end Check;
   begin
      Check (Seeded => False);
      Check (Seeded => True);
   end No_Traits_Wanted;

   procedure A_Full_Personality (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;

      procedure Notice_On (Text : String; Day : Positive) is
         Digit : constant Character := Character'Val (48 + Day);
      begin
         Notice
           (W, Text, "episode claude:n" & Digit,
            "2026-01-0" & Digit & "T12:00:00Z");
      end Notice_On;
   begin
      Record_Answer (W, "s1", "28");
      Seed (W);
      for I in 1 .. Personalities.Most_Traits - 1 loop
         for Day in 2 .. 4 loop
            Notice_On ("Trait" & I'Image, Day);
         end loop;
      end loop;
      Notice_On (A_Trait, 5);
      Notice_On (A_Trait, 6);
      W.Model.Says (Replay).Append (+Shows_Trait (A_Trait));
      Sleep_Well (W);
      Assert
        (Character_Of (W).Traits.Last_Index = Personalities.Most_Traits
         and then Newest_Trait (W).Text = A_Trait
         and then not Character_Of (W).Traits.Last_Element.Is_Seed,
         "the one that has not shown for the longest time goes");
      Assert
        (Has
           (Report_Of (W, "2026-02-01"),
            "- ""Be curious."" is no longer a part of it. It last showed on "
            & "2026-01-01. It was the seed, of which nothing is left."),
         "the report: " & Report_Of (W, "2026-02-01"));
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_Full_Personality;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Sleeps");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Correction_Becomes_A_Fragment'Access,
         "A correction becomes a fragment that wakes at the same prompt");
      Register_Routine
        (T, Only_New_Turns_Again'Access,
         "A session is not replayed twice, but its new turns are");
      Register_Routine
        (T, No_Other_Harness'Access,
         "No turn of another harness is in a prompt");
      Register_Routine
        (T, An_Answer_That_Is_No_JSON'Access,
         "An answer that is no JSON is skipped");
      Register_Routine
        (T, The_Budget'Access,
         "The budget ends a run, and the next one goes on");
      Register_Routine
        (T, One_Run_At_A_Time'Access, "A second run does nothing");
      Register_Routine
        (T, A_Model_That_Fails'Access, "A model that gives no answer");
      Register_Routine
        (T, Notes_Become_Fragments'Access,
         "Used and changed notes become fragments");
      Register_Routine
        (T, A_Note_Is_Read_Again'Access,
         "A note that is read again confirms its fragments");
      Register_Routine
        (T, A_Note_A_Nap_Took_In'Access,
         "What a nap took in from a note does not stand in for the run");
      Register_Routine
        (T, A_Note_With_A_Forgotten_One'Access,
         "A note with a forgotten fragment is left alone until it changes");
      Register_Routine
        (T, Triggers_Are_Tested'Access,
         "Triggers that fire for nothing are narrowed or dropped");
      Register_Routine
        (T, Empty_Sessions_Take_No_Place'Access,
         "Triggers are not tested on sessions that left nothing");
      Register_Routine
        (T, Triggers_Of_A_Joined_One'Access,
         "New triggers are tested also after a join");
      Register_Routine
        (T, The_Later_Test_Wins'Access,
         "Of two with the same version the one tested later wins");
      Register_Routine
        (T, A_Person_Decides'Access, "Otherwise a person decides");
      Register_Routine
        (T, A_Guess_Goes_Unless_Used'Access,
         "A guess goes after three runs unless it is used");
      Register_Routine
        (T, The_Report'Access, "What the report says");
      Register_Routine
        (T, A_Session_That_Wrote_None'Access,
         "A session that wrote no experience gets some");
      Register_Routine
        (T, A_Session_That_Wrote_Some'Access,
         "One that wrote some gets none, nor any with the setting off");
      Register_Routine
        (T, Nothing_Newer_Is_Replaced'Access,
         "An older session replaces nothing newer");
      Register_Routine
        (T, An_Older_Stand_Is_Carried_On'Access,
         "An older stand is carried on");
      Register_Routine
        (T, A_Stand_A_Run_Wrote'Access,
         "A stand that a run brought up to date stays");
      Register_Routine
        (T, An_Experience_Acted_On'Access,
         "An experience that was acted on is used");
      Register_Routine
        (T, Cut_Off_By_The_Budget'Access,
         "What was found before the budget ended is kept");
      Register_Routine
        (T, The_Same_On_Three_Days'Access,
         "Experiences of three days that say the same give a candidate");
      Register_Routine
        (T, No_Group'Access,
         "Those of two days or of two projects give none");
      Register_Routine
        (T, When_It_Is_Asked'Access,
         "Whether some say the same is asked only with news");
      Register_Routine
        (T, After_A_Light_Sleep'Access, "After a light sleep");
      Register_Routine
        (T, A_Trait_Enters'Access,
         "A trait of three sessions on three days enters the personality");
      Register_Routine
        (T, Noticed_By_The_Session_Too'Access,
         "What a session noticed itself counts with the replay, once");
      Register_Routine
        (T, A_Trait_In_Two_Parts'Access,
         "A session replayed in two parts counts once");
      Register_Routine
        (T, Traits_Of_Two_Harnesses'Access,
         "Sessions of two harnesses count together");
      Register_Routine
        (T, No_Traits_Wanted'Access,
         "Without a seed or with the setting off no trait is asked for");
      Register_Routine
        (T, A_Full_Personality'Access,
         "A full personality gives up one for a new one");
   end Register_Tests;

end Synapse.Brain.Agents.Sleeps.Tests;
