with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Exceptions;

with Synapse.Adapters.Dir_Lock;
with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Agents.Sleep_Prompts;
with Synapse.Brain.Agents.Transcript_Files;
with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Agents.Trigger_Tests;
with Synapse.Brain.Base;
with Synapse.Brain.Cues;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lookups;
with Synapse.Brain.Naps;
with Synapse.Brain.Personalities;
with Synapse.Brain.Record_File;
with Synapse.Brain.Reports;
with Synapse.Brain.Secrets;
with Synapse.Brain.Sleep_Choices;
with Synapse.Brain.Sleep_History;
with Synapse.Brain.Store;
with Synapse.Core.Note_Text;

package body Synapse.Brain.Agents.Sleeps is

   use Ada.Strings.Unbounded;
   use type Harness_Kind;
   use type Core.Text_Lists.Vector;
   use type Entries.Entry_Kind;
   use type Experiences.Experience_Kind;

   package Dir_Lock renames Synapse.Adapters.Dir_Lock;
   package Prompts renames Synapse.Brain.Agents.Sleep_Prompts;

   Oldest_Session : constant := 30 * 24 * 3_600;   --  seconds
   Most_Tested    : constant := 100;               --  sessions

   --  A cue is a frequent mistake when its command failed in so many
   --  sessions.
   Often_Failed : constant := 5;

   --  With so many runs after it, a guess that nobody used goes.
   Guess_Runs : constant := 3;

   --  Up to which tenth of the budget each step may go. What one step leaves
   --  is there for the next.
   Replay_Share   : constant := 5;
   Condense_Share : constant := 8;
   Compare_Share  : constant := 9;
   Dream_Share    : constant := 10;

   --  So many experiences of a topic, and days of them together, are needed
   --  to look for some that say the same. A group needs the days too.
   Least_Experiences : constant := 3;
   Days_For_A_Fact   : constant := 3;

   --  The tokens set aside for an answer.
   Answer_Room : constant := 1_000;

   --  So many questions in a row without an answer end the run.
   Most_Failures : constant := 2;

   Unwritten : exception;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Date_Of (Time : String) return String is
     (if Time'Length < 10 then ""
      else Time (Time'First .. Time'First + 9));

   --  Time in seconds, or 0 when it is none.
   function Seconds (Time : String) return Long_Long_Integer is
      Valid  : Boolean;
      Result : Long_Long_Integer;
   begin
      Core.Note_Text.Parse_Instant_Seconds (Time, Valid, Result);
      return (if Valid then Result else 0);
   end Seconds;

   --  Which fragment of a note is a new version of which: they share at
   --  least half of the words of the shorter one, common words aside.
   function Is_Version_Of
     (Left, Right : String; Common : Core.Text_Lists.Set) return Boolean
   is
      function Telling (Text : String) return Core.Text_Lists.Set is
         Result : Core.Text_Lists.Set;
      begin
         for Word of Cues.Words_Of (Text) loop
            if not Common.Contains (To_String (Word)) then
               Result.Include (To_String (Word));
            end if;
         end loop;
         return Result;
      end Telling;

      L      : constant Core.Text_Lists.Set := Telling (Left);
      R      : constant Core.Text_Lists.Set := Telling (Right);
      Shared : constant Natural := Natural (L.Intersection (R).Length);
   begin
      return
        Shared > 0
        and then
          Shared * 2 >= Natural'Min (Natural (L.Length), Natural (R.Length));
   end Is_Version_Of;

   --  A note that can be condensed.
   type Candidate is record
      Locator : Unbounded_String;

      --  The place of its last use in the record, or 0.
      Used    : Natural := 0;

      --  In seconds.
      Changed : Long_Long_Integer := 0;
   end record;

   function Goes_First (Left, Right : Candidate) return Boolean is
     (if Left.Used /= Right.Used then Left.Used > Right.Used
      elsif Left.Changed /= Right.Changed then Left.Changed > Right.Changed
      else Left.Locator < Right.Locator);

   package Candidate_Vectors is new
     Ada.Containers.Vectors (Positive, Candidate);
   package Sorting is new Candidate_Vectors.Generic_Sorting (Goes_First);

   function Is_Later (Left, Right : Experiences.Experience) return Boolean is
     (Experiences.Instant (Left.Changed)
      > Experiences.Instant (Right.Changed));

   package Latest_First is new
     Experiences.Experience_Vectors.Generic_Sorting (Is_Later);

   --  On how many days Items were written, all together.
   function Days_Of
     (Items : Experiences.Experience_Vectors.Vector) return Natural
   is
      Days : Core.Text_Lists.Set;
   begin
      for E of Items loop
         Days.Union (E.Days);
      end loop;
      return Natural (Days.Length);
   end Days_Of;

   function Run
     (Root      : String;
      Harness   : Models.Asked_Harness;
      From      : in out Source.Source'Class;
      Asked     : in out Model'Class;
      Runner    : in out Ports.Process_Runner.Runner'Class;
      Clock     : Ports.Clock.Clock'Class;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Outcome
   is
      Lock    : Dir_Lock.Lock;
      Result  : Outcome;
      Common  : constant Core.Text_Lists.Set :=
        Naps.Common_Words.Union (Stopwords);
      B       : Base.Base;
      History : Sleep_History.History;
      Report  : Reports.Report;
      Left    : Reports.Left_Over;

      --  When the run began.
      Began   : constant String := Clock.Timestamp;

      --  The date of the last sleep run of any harness before this one, or "".
      --  A light sleep does not count, because it asks nothing.
      Last_Run : Unbounded_String;

      --  The fragments that got their text in this run, and what a replay in
      --  this run found used.
      Fresh   : Core.Text_Lists.Set;
      In_Use  : Core.Text_Lists.Set;

      ------------------------------------------------------------------------
      --  Writing and asking
      ------------------------------------------------------------------------

      --  Adds Items to the record, to B and to the report. The time and the
      --  harness are set here, except for a time that is there.
      procedure Write (Items : Entries.Entry_Vectors.Vector) is
         Whole : Entries.Entry_Vectors.Vector := Items;
         Now   : constant Unbounded_String := +Clock.Timestamp;
      begin
         for E of Whole loop
            E.Origin := Origin_Of (Harness);
            if E.At_Time = "" then
               E.At_Time := Now;
            end if;
         end loop;
         if not Store.Add (Root, Whole) then
            raise Unwritten with "the record cannot be written";
         end if;
         for E of Whole loop
            Reports.Note (Report, E, B);
            if E.Kind = Entries.Fragment_Made
              and then
                (not B.Fragments.Contains (To_String (E.Made.Id))
                 or else
                   B.Fragments (To_String (E.Made.Id)).Text /= E.Made.Text)
            then
               Fresh.Include (To_String (E.Made.Id));
            elsif E.Kind = Entries.Used then
               In_Use.Include (To_String (E.Target));
            end if;
            Base.Apply (B, E, B.Ordinal + 1, Settings);
         end loop;
      end Write;

      procedure Write (E : Entries.Item) is
      begin
         Write (Entries.Entry_Vectors.To_Vector (E, 1));
      end Write;

      --  What this run may use.
      Budget : Natural := 0;

      --  What a question costs beyond its text, as the last one showed: a
      --  harness adds its own instructions.
      Overhead : Natural := 0;

      Answers  : Natural := 0;
      Failures : Natural := 0;

      --  No more questions: a quota was reached, or the model gives none.
      Is_Over : Boolean := False;

      type Ask_Result is (Answered, Unanswered, Not_Asked);

      --  Asks Prompt, unless that could go over Share tenths of the budget.
      procedure Ask
        (Prompt : String;
         Share  : Positive;
         Answer : out Unbounded_String;
         Got    : out Ask_Result)
      is
         Plain : constant Natural := Prompt'Length / 4 + Answer_Room;
      begin
         Answer := Null_Unbounded_String;
         Got := Not_Asked;
         if Is_Over
           or else Prompt'Length > Models.Largest_Prompt
           or else
             Long_Long_Integer (Result.Tokens)
             + Long_Long_Integer (Plain)
             + Long_Long_Integer (Overhead)
             > Long_Long_Integer (Budget) * Long_Long_Integer (Share) / 10
         then
            return;
         end if;
         declare
            Reply : constant Models.Reply := Asked.Ask (Prompt);
         begin
            Dir_Lock.Renew (Lock);
            if Reply.Tokens > 0 then
               Result.Tokens :=
                 (if Reply.Tokens > Natural'Last - Result.Tokens
                  then Natural'Last
                  else Result.Tokens + Reply.Tokens);
               Overhead := Integer'Max (0, Reply.Tokens - Plain);
               Write
                 (Entries.Item'
                    (Kind   => Entries.Asked,
                     Cost   => Reply.Tokens,
                     others => <>));
            end if;
            if Reply.Succeeded then
               Answers := Answers + 1;
               Failures := 0;
               Answer := Reply.Answer;
               Got := Answered;
            else
               Failures := Failures + 1;
               Result.Problem := Reply.Message;
               Is_Over :=
                 Reply.Out_Of_Quota or else Failures = Most_Failures;
               Got := Unanswered;
            end if;
         end;
      end Ask;

      function Turns_Of
        (S : Sleep_History.Episode) return Conversations.Turn_Vectors.Vector
      is
         Text : constant Transcript_Files.Maybe_Text :=
           Transcript_Files.Text_Of (S.Started, Runner);
         None : Conversations.Turn_Vectors.Vector;
      begin
         return
           (if Text.Found
            then
              Transcripts.Read
                (Harness_Of (S.Started.Origin), To_String (Text.Value))
            else None);
      end Turns_Of;

      --  Whether B has Text, and it can come up at Topic.
      function Is_Known (Text, Topic : Unbounded_String) return Boolean is
        (for some F of B.Fragments =>
           Lookups.May_Come_Up (F.Topic, F.Is_Private, Topic)
           and then
             Cues.Words_Of (To_String (F.Text))
             = Cues.Words_Of (To_String (Text)));

      --  D as the fragment Id, or as a new one when that is "". Its triggers
      --  are tested in this run. It is private only when it takes the place
      --  of a private one.
      function Fragment_Of
        (D : Prompts.Draft; Topic : Unbounded_String; Id : String := "")
         return Fragments.Fragment
      is
         F : Fragments.Fragment :=
           (Id         => +Id,
            Text       => D.Text,
            Topic      => Topic,
            Is_Private =>
              B.Fragments.Contains (Id) and then B.Fragments (Id).Is_Private,
            Triggers   => D.Triggers,
            Foreign    => D.Foreign,
            Version    => D.Version,
            Tested     => D.Tested,
            others     => <>);
      begin
         if Id = "" then
            F.Id := +Base.Id_For (B, F);
         end if;
         for T of F.Triggers loop
            T.Id := +Fragments.Id_For (T, To_String (F.Id));
            History.New_Triggers.Include (To_String (T.Id));
         end loop;
         return F;
      end Fragment_Of;

      ------------------------------------------------------------------------
      --  Replay
      ------------------------------------------------------------------------

      function Title_Of (Locator : String) return String is
        (if B.Items.Contains (Locator)
         then """" & To_String (B.Items (Locator).Title) & """"
         else Locator);

      --  What S wrote to the source itself, as titles.
      procedure Add_Written
        (Turns : Conversations.Turn_Vectors.Vector;
         Lines : in out Core.Text_Lists.Vector)
      is
         use type Conversations.Turn_Kind;
      begin
         for Turn of Turns loop
            if Turn.Kind = Conversations.Command then
               for Call of
                 Situations.Synapse_Calls (To_String (Turn.Text))
               loop
                  if To_String (Call (1))
                     in "vault-write" | "vault-patch" | "vault-edit"
                    and then Situations.Note_Of (Call) /= ""
                  then
                     declare
                        Line : constant Unbounded_String :=
                          +("the note "
                             & Title_Of (Situations.Note_Of (Call)));
                     begin
                        if not Lines.Contains (Line) then
                           Lines.Append (Line);
                        end if;
                     end;
                  end if;
               end loop;
            end if;
         end loop;
      end Add_Written;

      --  Works the answer for a part of S into the record.
      procedure Keep_Replay
        (S      : Sleep_History.Episode;
         Turns  : Conversations.Turn_Vectors.Vector;
         Shows  : Prompts.Part;
         Answer : Prompts.Replay_Answer)
      is
         Id      : constant Unbounded_String := S.Started.Episode;
         Topic   : constant Unbounded_String := S.Started.Topic;
         Items   : Entries.Entry_Vectors.Vector;
         Made    : Core.Text_Lists.Set;
         Marks   : Entries.Item (Entries.Replayed);
      begin
         if Answer.Ok then
            for Target of Answer.Used loop
               Items.Append
                 (Entries.Item'
                    (Kind    => Entries.Used,
                     Episode => Id,
                     Topic   => Topic,
                     Target  => Target,
                     others  => <>));
            end loop;
            for D of Answer.Lessons loop
               declare
                  F : Fragments.Fragment := Fragment_Of (D, Topic);
               begin
                  F.Source :=
                    +Fragments.Episode_Source
                         (Image (Harness), To_String (Id));
                  if D.Version /= "" then
                     F.Tested :=
                       +Date_Of
                          (To_String
                             (if Turns (D.Turn).At_Time /= ""
                              then Turns (D.Turn).At_Time
                              else S.Started.At_Time));
                  end if;
                  if not Is_Known (D.Text, Topic)
                    and then not Made.Contains (To_String (F.Id))
                  then
                     Made.Include (To_String (F.Id));
                     Items.Append
                       (Entries.Item'
                          (Kind    => Entries.Fragment_Made,
                           Episode => Id,
                           Topic   => Topic,
                           Made    => F,
                           others  => <>));
                  end if;
               end;
            end loop;
            Marks.Corrections := Answer.Corrections;
         end if;
         Marks.Episode := Id;
         Marks.Topic   := Topic;
         Marks.Count := Shows.Last;
         Items.Append (Marks);
         --  In one batch, so that no lesson is kept without the count that
         --  says where it came from.
         Write (Items);
      end Keep_Replay;

      --  Takes the experiences from their file again: this run, or a session
      --  that is at work, may have written some since.
      procedure Read_Experiences is
      begin
         B.Experiences := Store.Open (Root, Settings).Base.Experiences;
      end Read_Experiences;

      --  The stand of Topic when it was last changed before Time, so that a
      --  session of that time may carry it on.
      function Stand_Before
        (Topic, Time : Unbounded_String)
         return Experiences.Maybe_Experience is
      begin
         for E of B.Experiences loop
            if E.Kind = Experiences.Stand and then E.What.Topic = Topic
              and then
                Experiences.Instant (E.Changed) < Experiences.Instant (Time)
            then
               return (Found => True, Value => E);
            end if;
         end loop;
         return (Found => False);
      end Stand_Before;

      --  When S was at the turn Last, or when it started if the transcript
      --  does not tell.
      function Time_Of
        (S     : Sleep_History.Episode;
         Turns : Conversations.Turn_Vectors.Vector;
         Last  : Positive) return Unbounded_String
      is
         Turn_Time : constant Unbounded_String :=
           Conversations.Time_Of (Turns (Last));
      begin
         return (if Turn_Time = "" then S.Started.At_Time else Turn_Time);
      end Time_Of;

      --  Adds New_Ones to Memories. A later one takes the place of one on the
      --  same matter.
      procedure Collect
        (Memories : in out Prompts.Memory_Vectors.Vector;
         New_Ones : Prompts.Memory_Vectors.Vector) is
      begin
         for M of New_Ones loop
            for I in reverse 1 .. Memories.Last_Index loop
               if Cues.Words_Of (To_String (Memories (I).Matter))
                 = Cues.Words_Of (To_String (M.Matter))
               then
                  Memories.Delete (I);
               end if;
            end loop;
            Memories.Append (M);
         end loop;
      end Collect;

      --  Writes the last of Memories, and Stand unless it is "", as what S
      --  remembers of Time. What is refused is left out.
      procedure Keep_Memories
        (S        : Sleep_History.Episode;
         Time     : Unbounded_String;
         Memories : Prompts.Memory_Vectors.Vector;
         Stand    : Unbounded_String)
      is
         Mine    : constant String :=
           Fragments.Episode_Source
             (Image (Harness), To_String (S.Started.Episode));
         Before  : constant Experiences.Maybe_Experience :=
           Stand_Before (S.Started.Topic, Time);
         Written : Core.Text_Lists.Vector;

         procedure Keep
           (Kind     : Experiences.Experience_Kind;
            Matter   : Unbounded_String;
            Text     : Unbounded_String;
            Triggers : Fragments.Trigger_Vectors.Vector;
            Replaces : String := "")
         is
            E       : Experiences.Experience;
            Id, Why : Unbounded_String;
         begin
            E.Kind := Kind;
            E.What.Title := Matter;
            E.What.Text := Text;
            E.What.Triggers := Triggers;
            E.What.Topic := S.Started.Topic;
            E.What.Source := +Mine;
            E.Made := Time;
            E.Changed := Time;
            Store.Remember (Root, E, Replaces, Settings, Id, Why);
            if Why = "" then
               --  The store added an entry to the record.
               B.Ordinal := B.Ordinal + 1;
               Written.Append (Id);
            end if;
         end Keep;
      begin
         --  A stand that is newer than Time refuses this one, because
         --  Replaces is not its id.
         if Stand /= "" then
            Keep
              (Experiences.Stand, Null_Unbounded_String, Stand, [],
               (if Before.Found then To_String (Before.Value.What.Id)
                else ""));
         end if;
         for I in
           Integer'Max
             (1, Memories.Last_Index - Settings.Experience_Episode + 1)
           .. Memories.Last_Index
         loop
            Keep
              (Memories (I).Kind, Memories (I).Matter, Memories (I).Text,
               Memories (I).Triggers);
         end loop;
         if not Written.Is_Empty then
            Read_Experiences;
         end if;
         for Id of Written loop
            --  Of one on which a later session wrote, only the day was added.
            if B.Experiences.Contains (To_String (Id))
              and then B.Experiences (To_String (Id)).What.Source = Mine
            then
               Reports.Note_Memory (Report, B.Experiences (To_String (Id)));
            end if;
         end loop;
      end Keep_Memories;

      function Personality_Now return Personalities.Personality is
        (if Settings.Personality
         then Personalities.State_Of (Store.Personality_Changes (Root))
         else (others => <>));

      --  Works the traits that showed in S into the personality.
      procedure Keep_Traits
        (S      : Sleep_History.Episode;
         Turns  : Conversations.Turn_Vectors.Vector;
         Traits : Prompts.Seen_Trait_Vectors.Vector)
      is
         Mine   : constant Unbounded_String :=
           +Fragments.Episode_Source
              (Image (Harness), To_String (S.Started.Episode));
         --  Read again, since sessions may have noticed some while the model
         --  was asked.
         Before : constant Personalities.Personality := Personality_Now;
         Seen   : Personalities.Sighting_Vectors.Vector;
         Added  : Personalities.Change_Vectors.Vector;
         Why    : Unbounded_String;
      begin
         for T of Traits loop
            Seen.Append
              (Personalities.Sighting'
                 (Id      => T.Id,
                  Text    => T.Text,
                  Episode => Mine,
                  Shown   => Time_Of (S, Turns, T.Turn)));
         end loop;
         Store.Notice_Traits
           (Root, Seen, Clock.Timestamp, Settings, Added, Why);
         if Why /= "" then
            Result.Problem := Why;
         else
            Reports.Note_Character (Report, Added, Before, Personality_Now);
         end if;
      end Keep_Traits;

      --  Goes on is False when the budget for the replay is used up.
      procedure Replay
        (S : in out Sleep_History.Episode; Goes_On : out Boolean)
      is
         Turns     : constant Conversations.Turn_Vectors.Vector :=
           Turns_Of (S);
         Shown     : Core.Text_Lists.Vector;
         Shown_Ids : Core.Text_Lists.Set;
         Stored    : Core.Text_Lists.Vector := S.Kept;
         Answer    : Unbounded_String;
         Got       : Ask_Result;

         --  A session that wrote experience itself knows better.
         Remembers : constant Boolean :=
           Settings.Experience and then not S.Remembers;
         Memories  : Prompts.Memory_Vectors.Vector;

         --  A run in the background that read to the end knows better too.
         Takes_Stand : constant Boolean :=
           Conversations.Goes_On_After (Turns, S.Stand_Steps);

         --  Where the work stands, as far as the replay has come, and whether
         --  that came from S.
         Stand     : Unbounded_String;
         Is_New    : Boolean := False;
      begin
         Goes_On := True;
         if S.Replayed >= Natural (Turns.Length) then
            return;
         end if;
         if Remembers then
            Read_Experiences;
            declare
               Before : constant Experiences.Maybe_Experience :=
                 Stand_Before
                   (S.Started.Topic, Time_Of (S, Turns, Turns.Last_Index));
            begin
               if Before.Found then
                  Stand := Before.Value.What.Text;
               end if;
            end;
         end if;
         for Target of S.Seen loop
            if B.Fragments.Contains (To_String (Target)) then
               Shown_Ids.Include (To_String (Target));
               Shown.Append
                 (+(To_String (Target) & " "
                    & To_String (B.Fragments (To_String (Target)).Text)));
            elsif B.Items.Contains (To_String (Target)) then
               Shown.Append (+("the note " & Title_Of (To_String (Target))));
            elsif B.Experiences.Contains (To_String (Target)) then
               Shown_Ids.Include (To_String (Target));
               Shown.Append
                 (+(To_String (Target) & " "
                    & To_String
                        (B.Experiences (To_String (Target)).What.Title & ": "
                         & B.Experiences (To_String (Target)).What.Text)));
            end if;
         end loop;
         Add_Written (Turns, Stored);
         while S.Replayed < Natural (Turns.Length) loop
            declare
               Shows       : constant Prompts.Part :=
                 Prompts.Next_Part (Turns, S.Replayed);

               --  Read for each part, so that it knows what the one before
               --  it noticed.
               Character   : constant Personalities.Personality :=
                 Personality_Now;
               Asks_Traits : constant Boolean := Character.Seed /= "";
               Trait_Ids   : Core.Text_Lists.Set;
            begin
               for T of Character.Traits loop
                  Trait_Ids.Include (To_String (T.Id));
               end loop;
               for T of Character.Candidates loop
                  Trait_Ids.Include (To_String (T.Id));
               end loop;
               Ask
                 (Prompts.Replay
                    (Turns, Shows, Shown, Stored, Remembers,
                     To_String (Stand), Asks_Traits, Character),
                  Replay_Share, Answer, Got);
               Goes_On := Got /= Not_Asked;
               exit when Got /= Answered;
               declare
                  Read : constant Prompts.Replay_Answer :=
                    Prompts.Read_Replay
                      (To_String (Answer), Turns, Shows, Shown_Ids, Harness,
                       Common, Trait_Ids);
               begin
                  Keep_Replay (S, Turns, Shows, Read);
                  if Read.Ok then
                     for D of Read.Lessons loop
                        Stored.Append (D.Text);
                     end loop;
                     S.Corrections.Append_Vector (Read.Corrections);
                     if Asks_Traits and then not Read.Traits.Is_Empty then
                        Keep_Traits (S, Turns, Read.Traits);
                     end if;
                     if Remembers then
                        Collect (Memories, Read.Memories);
                        for M of Read.Memories loop
                           Stored.Append
                             (+("a memory, " & To_String (M.Matter) & ": "
                                & To_String (M.Text)));
                        end loop;
                        if Takes_Stand and then Read.Stand /= "" then
                           Stand := Read.Stand;
                           Is_New := True;
                        end if;
                     end if;
                  end if;
               end;
               S.Replayed := Shows.Last;
            end;
         end loop;
         if Is_New or else not Memories.Is_Empty then
            Keep_Memories
              (S, Time_Of (S, Turns, S.Replayed), Memories,
               (if Is_New then Stand else Null_Unbounded_String));
         end if;
         if S.Replayed < Natural (Turns.Length) then
            Left.Episodes := Left.Episodes + 1;
         end if;
      end Replay;

      procedure Replay_Sessions is
         Now     : constant Long_Long_Integer := Seconds (Clock.Timestamp);
         Goes_On : Boolean := True;
      begin
         for S of History.Episodes loop
            if Harness_Of (S.Started.Origin) = Harness
              and then
                Now - Seconds (To_String (S.Started.At_Time))
                <= Oldest_Session
            then
               if Goes_On then
                  Replay (S, Goes_On);
               elsif S.Replayed = 0 then
                  --  Whether one that was replayed has new turns would only
                  --  show in its transcript.
                  Left.Episodes := Left.Episodes + 1;
               end if;
            end if;
         end loop;
      end Replay_Sessions;

      ------------------------------------------------------------------------
      --  Condensing notes
      ------------------------------------------------------------------------

      --  Whether there is a fragment of the note, other than a guess and the
      --  one a nap took in.
      function Has_Fragment_From (Locator : String) return Boolean is
        (for some F of B.Fragments =>
           F.Source = Locator and then not F.Guess
           and then not
             (B.Taken.Contains (Locator)
              and then B.Taken (Locator).Id = F.Id));

      function Candidates return Candidate_Vectors.Vector is
         Found   : Candidate_Vectors.Vector;
         Changes : constant Source.Changes :=
           From.Changed_Since (To_String (History.Began));

         function Known (Locator : String) return Sleep_History.Note is
           (if History.Notes.Contains (Locator) then History.Notes (Locator)
            else (others => <>));

         Changed : Core.Text_Lists.Set;

         --  Those of which a fragment was forgotten, and that changed since.
         Renewed : Core.Text_Lists.Set;
      begin
         for It of Changes.Changed loop
            declare
               Locator : constant String := To_String (It.Locator);
               N       : constant Sleep_History.Note := Known (Locator);
               At_Time : constant Long_Long_Integer :=
                 Seconds (To_String (It.Changed));
            begin
               if N.Forgotten_At /= ""
                 and then At_Time > Seconds (To_String (N.Forgotten_At))
               then
                  Renewed.Include (Locator);
               end if;
               if (N.Forgotten_At = "" or else Renewed.Contains (Locator))
                 and then
                   (N.Condensed = 0
                    or else At_Time >= Seconds (To_String (N.Read_At)))
               then
                  Changed.Include (Locator);
                  Found.Append (Candidate'(It.Locator, N.Used, At_Time));
               end if;
            end;
         end loop;
         for C in History.Notes.Iterate loop
            declare
               Locator : constant String := Sleep_History.Note_Maps.Key (C);
               N       : Sleep_History.Note renames History.Notes (C);
            begin
               if N.Used > N.Condensed
                 and then Changes.Present.Contains (Locator)
                 and then not Changed.Contains (Locator)
                 and then
                   (N.Forgotten_At = "" or else Renewed.Contains (Locator))
                 and then
                   (N.Condensed = 0
                    or else
                      (N.Gave_Fragments
                       and then not Has_Fragment_From (Locator)))
               then
                  Found.Append (Candidate'(+Locator, N.Used, 0));
               end if;
            end;
         end loop;
         Sorting.Sort (Found);
         return Found;
      end Candidates;

      --  Works the fragments of a note into the record. One that is a new
      --  version of an old one keeps its id, and so its place in the list;
      --  an old one that is no longer there goes. Those that a session or a
      --  person made, and pinned ones, stay as they are.
      procedure Keep_Condensed
        (It      : Source.Item;
         Read_At : Unbounded_String;
         Drafts  : Prompts.Draft_Vectors.Vector)
      is
         Old   : Core.Text_Lists.Set;
         Gone  : Entries.Entry_Vectors.Vector;
         Items : Entries.Entry_Vectors.Vector;
         Made  : Core.Text_Lists.Set;

         --  The old fragment that Text is a version of, or "".
         function Older (Text : String) return String is
         begin
            for Id of Old loop
               if Is_Version_Of
                    (Text, To_String (B.Fragments (Id).Text), Common)
               then
                  return Id;
               end if;
            end loop;
            return "";
         end Older;

         Mark : Entries.Item (Entries.Condensed);
      begin
         for F of B.Fragments loop
            if F.Source = It.Locator and then not F.Guess
              and then History.From_Notes.Contains (To_String (F.Id))
              and then not B.Pins.Contains (To_String (F.Id))
            then
               Old.Include (To_String (F.Id));
            end if;
         end loop;

         for D of Drafts loop
            declare
               Text   : constant String := To_String (D.Text);
               Same   : constant String :=
                 To_String (Fragment_Of (D, It.Topic).Id);
               Before : constant String :=
                 (if Old.Contains (Same) then Same
                  elsif Is_Known (D.Text, It.Topic) then ""
                  else Older (Text));
               F      : Fragments.Fragment;
            begin
               if Before /= "" or else not Is_Known (D.Text, It.Topic) then
                  F :=
                    Fragment_Of
                      (D, It.Topic, (if Before = "" then Same else Before));
                  F.Source := It.Locator;
                  F.Title  := It.Title;
                  Old.Exclude (Before);
                  if not Made.Contains (To_String (F.Id)) then
                     Made.Include (To_String (F.Id));
                     History.From_Notes.Include (To_String (F.Id));
                     Items.Append
                       (Entries.Item'
                          (Kind    => Entries.Fragment_Made,
                           At_Time => Read_At,
                           Topic   => It.Topic,
                           Made    => F,
                           others  => <>));
                  end if;
               else
                  --  An unchanged text under the id it got as a version, or
                  --  of one that this run did not make. The note still says
                  --  it, so it is made again as it is.
                  for F of B.Fragments loop
                     if Cues.Words_Of (To_String (F.Text))
                        = Cues.Words_Of (Text)
                     then
                        Old.Exclude (To_String (F.Id));
                        if F.Source = It.Locator and then not F.Guess
                          and then not Made.Contains (To_String (F.Id))
                        then
                           Made.Include (To_String (F.Id));
                           Items.Append
                             (Entries.Item'
                                (Kind    => Entries.Fragment_Made,
                                 At_Time => Read_At,
                                 Topic   => It.Topic,
                                 Made    => F,
                                 others  => <>));
                        end if;
                     end if;
                  end loop;
               end if;
            end;
         end loop;

         --  Those that are gone go first, so that they push nothing out.
         for Id of Old loop
            Gone.Append
              (Entries.Item'
                 (Kind    => Entries.Retired,
                  Topic   => It.Topic,
                  Target  => +Id,
                  others  => <>));
         end loop;
         Gone.Append_Vector (Items);
         Mark.At_Time := Read_At;
         Mark.Topic   := It.Topic;
         Mark.Target  := It.Locator;
         Gone.Append (Mark);
         Write (Gone);
      end Keep_Condensed;

      procedure Condense_Notes is
         Found  : constant Candidate_Vectors.Vector := Candidates;
         Answer : Unbounded_String;
         Got    : Ask_Result;
      begin
         for I in 1 .. Found.Last_Index loop
            declare
               C       : Candidate renames Found (I);
               Locator : constant String := To_String (C.Locator);
               Read_At : constant Unbounded_String := +Clock.Timestamp;
               Text    : constant Source.Maybe_Text := From.Read (Locator);
               It      : constant Source.Maybe_Item :=
                 From.Describe (Locator);
            begin
               if Text.Found and then It.Found then
                  Ask
                    (Prompts.Condense
                       (To_String (It.Value.Title), To_String (Text.Value)),
                     Condense_Share, Answer, Got);
                  if Got = Not_Asked then
                     Left.Notes :=
                       Left.Notes + Found.Last_Index - I + 1;
                     return;
                  elsif Got = Unanswered then
                     Left.Notes := Left.Notes + 1;
                  else
                     declare
                        Read : constant Prompts.Condensed_Answer :=
                          Prompts.Read_Condensed
                            (To_String (Answer), Common);
                        Mark : Entries.Item (Entries.Condensed);
                     begin
                        if Read.Ok then
                           Keep_Condensed (It.Value, Read_At, Read.Drafts);
                        else
                           --  Asking the same again would most likely give
                           --  no better answer.
                           Mark.At_Time := Read_At;
                           Mark.Topic   := It.Value.Topic;
                           Mark.Target  := It.Value.Locator;
                           Write (Mark);
                        end if;
                     end;
                  end if;
               end if;
            end;
         end loop;
      end Condense_Notes;

      ------------------------------------------------------------------------
      --  Testing triggers
      ------------------------------------------------------------------------

      --  Tries Probes, and counts for All_Cues in how many sessions their
      --  commands failed. Both in one go, because reading the transcripts is
      --  what takes the time. A session that left nothing takes no place among
      --  the newest: a program may start one every few minutes.
      procedure Try_All
        (Probes   : in out Trigger_Tests.Probe_Vectors.Vector;
         All_Cues : in out Trigger_Tests.Probe_Vectors.Vector)
      is
         Tested : Natural := 0;
      begin
         if Probes.Is_Empty and then All_Cues.Is_Empty then
            return;
         end if;
         for S of History.Episodes loop
            exit when Tested = Most_Tested;
            declare
               Over : constant Trigger_Tests.Session :=
                 (Harness     => Harness_Of (S.Started.Origin),
                  Topic       => S.Started.Topic,
                  Turns       => Turns_Of (S),
                  Corrections => S.Corrections);
            begin
               if not Over.Turns.Is_Empty then
                  Tested := Tested + 1;
                  Trigger_Tests.Try
                    (Probes, Over, Examples_From => Harness,
                     Own => Settings.Irreversible);
                  Trigger_Tests.Count_Failures (All_Cues, Over);
               end if;
            end;
         end loop;
      end Try_All;

      function Is_Due (T : Fragments.Trigger) return Boolean is
        (History.New_Triggers.Contains (To_String (T.Id)));

      procedure Drop (P : Trigger_Tests.Probe) is
      begin
         Write
           (Entries.Item'
              (Kind       => Entries.Trigger_Dropped,
               Topic      => P.Topic,
               Target     => P.Fragment_Id,
               Trigger_Id => P.Trigger.Id,
               others     => <>));
      end Drop;

      procedure Test_Triggers is
         Probes   : Trigger_Tests.Probe_Vectors.Vector;
         Useless  : Trigger_Tests.Probe_Vectors.Vector;
         All_Cues : Trigger_Tests.Probe_Vectors.Vector;
         None     : Trigger_Tests.Probe_Vectors.Vector;

         --  The too broad ones that got a narrower cue, and at the same
         --  place that cue.
         Broad    : Trigger_Tests.Probe_Vectors.Vector;
         Narrower : Trigger_Tests.Probe_Vectors.Vector;

         procedure Ask_For_Narrower (P : Trigger_Tests.Probe) is
            Answer : Unbounded_String;
            Got    : Ask_Result;
         begin
            Ask
              (Prompts.Narrow
                 (To_String (B.Fragments (To_String (P.Fragment_Id)).Text),
                  P.Trigger, P.Examples),
               Condense_Share, Answer, Got);
            --  Without an answer it stays as it is, for the next run.
            if Got /= Answered then
               Left.Cues := Left.Cues + 1;
               return;
            end if;
            declare
               Read : constant Prompts.Narrowed_Answer :=
                 Prompts.Read_Narrowed
                   (To_String (Answer), P.Trigger, Common);
               T    : Fragments.Trigger;
            begin
               if Read.Ok then
                  T := Read.Trigger;
                  T.Id := +Fragments.Id_For (T, To_String (P.Fragment_Id));
               end if;
               if not Read.Ok or else T.Id = P.Trigger.Id then
                  Drop (P);
               else
                  Broad.Append (P);
                  Narrower.Append
                    (Trigger_Tests.Probe'
                       (Fragment_Id => P.Fragment_Id,
                        Topic       => P.Topic,
                        Is_Private  => P.Is_Private,
                        Source      => P.Source,
                        Trigger     => T,
                        others      => <>));
               end if;
            end;
         end Ask_For_Narrower;
      begin
         for F of B.Fragments loop
            for T of F.Triggers loop
               declare
                  P         : constant Trigger_Tests.Probe :=
                    (Fragment_Id => F.Id,
                     Topic       => F.Topic,
                     Is_Private  => F.Is_Private,
                     Source      => F.Source,
                     Trigger     => T,
                     others      => <>);
                  Is_Common : constant Boolean :=
                    Trigger_Tests.Has_Only_Common_Words (T, Common);
               begin
                  if not Is_Common then
                     All_Cues.Append (P);
                  end if;
                  if Is_Due (T)
                    and then not B.Pins.Contains (To_String (F.Id))
                  then
                     if Is_Common then
                        Useless.Append (P);
                     else
                        Probes.Append (P);
                     end if;
                  end if;
               end;
            end loop;
         end loop;
         for P of Useless loop
            Drop (P);
         end loop;

         Try_All (Probes, All_Cues);
         for P of Probes loop
            if Trigger_Tests.Is_Too_Broad (P) then
               Ask_For_Narrower (P);
            end if;
         end loop;

         Try_All (Narrower, None);
         for I in 1 .. Narrower.Last_Index loop
            if not Trigger_Tests.Is_Too_Broad (Narrower (I)) then
               Write
                 (Entries.Item'
                    (Kind        => Entries.Trigger_Set,
                     Topic       => Narrower (I).Topic,
                     Target      => Narrower (I).Fragment_Id,
                     New_Trigger => Narrower (I).Trigger,
                     others      => <>));
            end if;
            Drop (Broad (I));
         end loop;

         --  Those that are still there.
         for P of All_Cues loop
            if P.Failed_In >= Often_Failed then
               declare
                  F : constant Fragments.Fragment :=
                    B.Fragments (To_String (P.Fragment_Id));
               begin
                  if (for some T of F.Triggers => T.Id = P.Trigger.Id) then
                     Reports.Note_Mistake
                       (Report, B, F, P.Trigger, P.Failed_In);
                  end if;
               end;
            end if;
         end loop;
      end Test_Triggers;

      ------------------------------------------------------------------------
      --  Comparing
      ------------------------------------------------------------------------

      --  Whether Later may take the place of Earlier without a person.
      function Wins (Later, Earlier : Fragments.Fragment) return Boolean is
        (Later.Version /= ""
         and then Later.Version = Earlier.Version
         and then Earlier.Tested /= ""
         and then Later.Tested > Earlier.Tested
         and then not B.Pins.Contains (To_String (Earlier.Id))
         and then (Earlier.Foreign or else not Later.Foreign));

      --  An entry about two fragments, of the topic of the first.
      procedure Write_Pair
        (Kind : Entries.Entry_Kind; Target, Other : Fragments.Fragment)
      is
         E : Entries.Item (Kind);
      begin
         E.Topic := Target.Topic;
         E.Target := Target.Id;
         E.Other := Other.Id;
         Write (E);
      end Write_Pair;

      procedure Compare_Fragments is
         Found  : constant Sleep_Choices.Pair_Vectors.Vector :=
           Sleep_Choices.Pairs (B, History, Fresh, Common);
         Shown  : Prompts.Fragment_Pairs.Vector;
         Answer : Unbounded_String;
         Got    : Ask_Result;
      begin
         if Found.Is_Empty then
            return;
         end if;
         for I in 1 .. Natural'Min (Prompts.Most_Pairs, Found.Last_Index) loop
            Shown.Append
              (Prompts.Fragment_Pair'
                 (B.Fragments (To_String (Found (I).Left)),
                  B.Fragments (To_String (Found (I).Right))));
         end loop;
         Ask (Prompts.Compare (Shown), Compare_Share, Answer, Got);
         if Got /= Answered then
            Left.Pairs := Natural (Found.Length);
            return;
         end if;
         Left.Pairs := Natural (Found.Length) - Natural (Shown.Length);
         for P of Shown loop
            Write_Pair (Entries.Compared, P.Left, P.Right);
         end loop;
         declare
            Read : constant Prompts.Compared_Answer :=
              Prompts.Read_Compared
                (To_String (Answer), Natural (Shown.Length));
         begin
            if not Read.Ok then
               return;
            end if;
            for I of Read.Contradictions loop
               declare
                  L : Fragments.Fragment renames Shown (I).Left;
                  R : Fragments.Fragment renames Shown (I).Right;
               begin
                  --  One that lost to another is out of the question.
                  if B.Fragments.Contains (To_String (L.Id))
                    and then B.Fragments.Contains (To_String (R.Id))
                  then
                     if Wins (L, R) then
                        Write_Pair (Entries.Retired, R, L);
                     elsif Wins (R, L) then
                        Write_Pair (Entries.Retired, L, R);
                     else
                        Write_Pair (Entries.Contradiction, L, R);
                     end if;
                  end if;
               end;
            end loop;
         end;
      end Compare_Fragments;

      ------------------------------------------------------------------------
      --  Experiences that may have become a fact
      ------------------------------------------------------------------------

      --  Those that are no candidates and were never decided, of the topics
      --  that have enough of them and a new one since Last_Run. The last
      --  changed first.
      function Undecided return Experiences.Experience_Vectors.Vector is
         package Topic_Maps is new
           Ada.Containers.Indefinite_Ordered_Maps
             (String, Experiences.Experience_Vectors.Vector,
              "=" => Experiences.Experience_Vectors."=");

         By_Topic : Topic_Maps.Map;
         Result     : Experiences.Experience_Vectors.Vector;
      begin
         for E of B.Experiences loop
            if E.Kind /= Experiences.Stand and then E.Marked = ""
              and then E.Decided = ""
            then
               if not By_Topic.Contains (To_String (E.What.Topic)) then
                  By_Topic.Insert (To_String (E.What.Topic), []);
               end if;
               By_Topic (To_String (E.What.Topic)).Append (E);
            end if;
         end loop;
         for Items of By_Topic loop
            if Natural (Items.Length) >= Least_Experiences
              and then Days_Of (Items) >= Days_For_A_Fact
              and then
                (for some E of Items =>
                   Date_Of (To_String (E.Changed)) >= To_String (Last_Run))
            then
               Result.Append_Vector (Items);
            end if;
         end loop;
         Latest_First.Sort (Result);
         return Result;
      end Undecided;

      procedure Find_Same is
         Shown  : Experiences.Experience_Vectors.Vector;
         Answer : Unbounded_String;
         Got    : Ask_Result;

         procedure Mark (Numbers : Prompts.Pair_Numbers.Vector) is
            Group : Experiences.Experience_Vectors.Vector;
            Why   : Unbounded_String;
         begin
            for I of Numbers loop
               Group.Append (Shown (I));
            end loop;
            Latest_First.Sort (Group);
            if (for all E of Group =>
                  E.What.Topic = Group.First_Element.What.Topic)
              and then Days_Of (Group) >= Days_For_A_Fact
            then
               Store.Mark
                 (Root, To_String (Group.First_Element.What.Id),
                  Clock.Timestamp, Why);
               --  It is refused when a session deleted it in the meantime.
               if Why = "" then
                  Reports.Note_Candidate (Report, Group, Group.First_Element);
               end if;
            end if;
         end Mark;
      begin
         if not Settings.Experience then
            return;
         end if;
         Read_Experiences;
         Shown := Undecided;
         if Shown.Is_Empty then
            return;
         end if;
         Ask (Prompts.Same_Matter (Shown), Compare_Share, Answer, Got);
         if Got /= Answered then
            return;
         end if;
         declare
            Read : constant Prompts.Same_Answer :=
              Prompts.Read_Same
                (To_String (Answer), Prompts.Most_That_Fit (Shown));
         begin
            if Read.Ok then
               for Numbers of Read.Groups loop
                  Mark (Numbers);
               end loop;
            end if;
         end;
      end Find_Same;

      ------------------------------------------------------------------------
      --  Dreaming
      ------------------------------------------------------------------------

      --  This run counts too: History was read before it began.
      procedure Drop_Guesses is
         Gone : Entries.Entry_Vectors.Vector;
      begin
         for C in History.Guesses.Iterate loop
            declare
               Id : constant String := Sleep_History.Guess_Maps.Key (C);
               G  : Sleep_History.Guess renames History.Guesses (C);
            begin
               if G.Runs + 1 >= Guess_Runs
                 and then not G.Was_Used
                 and then not In_Use.Contains (Id)
                 and then not B.Pins.Contains (Id)
                 and then B.Fragments.Contains (Id)
               then
                  Gone.Append
                    (Entries.Item'
                       (Kind    => Entries.Retired,
                        Topic   => B.Fragments (Id).Topic,
                        Target  => +Id,
                        others  => <>));
               end if;
            end;
         end loop;
         if not Gone.Is_Empty then
            Write (Gone);
         end if;
      end Drop_Guesses;

      procedure Dream is
         Three  : constant Core.Text_Lists.Vector :=
           Sleep_Choices.Far_Apart
             (B, Date_Of (Began) & " " & Image (Harness));
         Notes  : Prompts.Dream_Notes;
         First  : Fragments.Fragment;
         Others_Wrote : Boolean := False;
         Answer : Unbounded_String;
         Got    : Ask_Result;
      begin
         if Three.Is_Empty then
            return;
         end if;
         First := B.Fragments (To_String (Three (1)));
         for I in Notes'Range loop
            declare
               F    : constant Fragments.Fragment :=
                 B.Fragments (To_String (Three (I)));
               Text : constant Source.Maybe_Text :=
                 From.Read (To_String (F.Source));
            begin
               if not Text.Found then
                  return;
               end if;
               Notes (I) :=
                 (Title => B.Items (To_String (F.Source)).Title,
                  Text  => Text.Value);
               Others_Wrote := Others_Wrote or else F.Foreign;
            end;
         end loop;
         Ask (Prompts.Dream (Notes), Dream_Share, Answer, Got);
         if Got /= Answered then
            return;
         end if;
         declare
            Read : constant Prompts.Condensed_Answer :=
              Prompts.Read_Dream (To_String (Answer), Common);
            F    : Fragments.Fragment;
         begin
            if not Read.Ok or else Read.Drafts.Is_Empty
              or else Is_Known (Read.Drafts (1).Text, First.Topic)
            then
               return;
            end if;
            F := Fragment_Of (Read.Drafts (1), First.Topic);
            F.Source := First.Source;
            F.Title := B.Items (To_String (First.Source)).Title;
            F.Guess := True;
            F.Foreign := F.Foreign or else Others_Wrote;
            Write
              (Entries.Item'
                 (Kind    => Entries.Fragment_Made,
                  Topic   => First.Topic,
                  Made    => F,
                  others  => <>));
         end;
      end Dream;

      ------------------------------------------------------------------------
      --  The report
      ------------------------------------------------------------------------

      --  What the sessions left since the last run.
      procedure Note_Sessions is
      begin
         for Query of History.Gaps loop
            Reports.Note_Gap (Report, To_String (Query));
         end loop;
         for C of History.Corrected loop
            Reports.Note_Correction
              (Report, B, C.Wrong,
               (if History.Known.Contains (To_String (C.Right))
                then
                  To_String (History.Known (To_String (C.Right)).Last.Text)
                else ""));
         end loop;
      end Note_Sessions;

      procedure Write_Report is
      begin
         Reports.Note_Use
           (Report, Result.Tokens, Budget, "token", Left,
            To_String (Result.Problem));
         if not Store.Add_Report
                  (Root, Date_Of (Began),
                   Reports.Text (Report, Image (Harness), Began))
           and then Result.Problem = ""
         then
            Result.Problem := +"the report cannot be written";
         end if;
      end Write_Report;

      --  Whether there is anything to report.
      Has_Begun : Boolean := False;

      ------------------------------------------------------------------------

      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      if Root = "" or else not Ada.Directories.Exists (Store.Folder (Root))
      then
         Result.Problem := +"there is no brain yet";
         return Result;
      end if;
      --  The lock is renewed after every question.
      Dir_Lock.Try_Acquire
        (Store.Sleep_Lock (Root), Store.Sleep_Stale_After, Lock);
      if not Dir_Lock.Held (Lock) then
         if Ada.Directories.Exists (Store.Sleep_Lock (Root)) then
            Result.State := Held;
         else
            Result.Problem := +"the folder of the brain cannot be written";
         end if;
         return Result;
      end if;

      declare
         use type Store.State;
         Opened : constant Store.Opened := Store.Open (Root, Settings);
      begin
         if Opened.State = Store.Unreadable then
            Result.Problem :=
              +"the brain cannot be read; `synapse brain nap` builds it again";
            return Result;
         end if;
         B := Opened.Base;
         for C in B.Last_Sleep.Iterate loop
            if Base.Last_Sleep_Maps.Key (C) /= ""
              and then Base.Last_Sleep_Maps.Element (C) > Last_Run
            then
               Last_Run := Base.Last_Sleep_Maps.Element (C);
            end if;
         end loop;
      end;
      Record_File.Read_From (Store.Record_Path (Root), 0, Items, Next);
      History := Sleep_History.Read (Items, Date_Of (Began));
      Budget := Integer'Max (0, Settings.Sleep_Tokens - History.Spent);

      --  At the start, so that a run that fails is not repeated today.
      Write
        (Entries.Item'
           (Kind   => Entries.Slept,
            Text   => +Store.Report_Path (Root, Date_Of (Began)),
            others => <>));
      Has_Begun := True;
      Note_Sessions;
      Replay_Sessions;
      Condense_Notes;
      Test_Triggers;
      Compare_Fragments;
      Find_Same;
      Drop_Guesses;
      Dream;

      declare
         use type Store.Nap_Result;
      begin
         if Store.Run_Nap
              (Root, From, Clock.Timestamp, Rebuild => True,
               Stopwords => Stopwords, Settings => Settings)
           = Store.Failed
         then
            Result.Problem := +"the nap after the sleep run failed";
            Write_Report;
            return Result;
         end if;
      end;
      if Result.Problem = "" or else Answers > 0 then
         Result.State := Done;
      end if;
      Write_Report;
      return Result;
   exception
      when Error : others =>
         Result.State := Failed;
         Result.Problem :=
           +Secrets.Redacted (Ada.Exceptions.Exception_Message (Error));
         if Has_Begun then
            Write_Report;
         end if;
         return Result;
   end Run;

end Synapse.Brain.Agents.Sleeps;
