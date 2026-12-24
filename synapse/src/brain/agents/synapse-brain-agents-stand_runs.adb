with Ada.Directories;
with Ada.Exceptions;

with Synapse.Adapters.Dir_Lock;
with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Agents.Sleep_Prompts;
with Synapse.Brain.Agents.Transcript_Files;
with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Record_File;
with Synapse.Brain.Secrets;
with Synapse.Brain.Sleep_History;
with Synapse.Brain.Store;
with Synapse.Core.Options;

package body Synapse.Brain.Agents.Stand_Runs is

   use Ada.Strings.Unbounded;
   use type Experiences.Experience_Kind;
   use type Store.State;

   package Dir_Lock renames Synapse.Adapters.Dir_Lock;
   package Prompts renames Synapse.Brain.Agents.Sleep_Prompts;

   package Episode_Options is new
     Synapse.Core.Options (Sleep_History.Episode);

   --  Between two looks at the lock, in seconds.
   Pause : constant Duration := 2.0;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Failure (Problem : Unbounded_String) return Outcome is
     (State => Failed, Problem => Problem);

   function Failure (Problem : String) return Outcome is
     (Failure (+Problem));

   function Run
     (Root     : String;
      Harness  : Models.Asked_Harness;
      Episode  : String;
      Asked    : in out Sleeps.Model'Class;
      Runner   : in out Ports.Process_Runner.Runner'Class;
      Clock    : Ports.Clock.Clock'Class;
      Settings : Adapters.Brain_Settings.Settings;
      Tries    : Positive := 150) return Outcome
   is
      Mine : constant Unbounded_String :=
        +Fragments.Episode_Source (Image (Harness), Episode);

      --  The session as the record tells of it now.
      function Session return Episode_Options.Option is
         Items : Entries.Entry_Vectors.Vector;
         Next  : Natural;
      begin
         Record_File.Read_From (Store.Record_Path (Root), 0, Items, Next);
         for S of Sleep_History.Read (Items, Today => "").Episodes loop
            if S.Started.Episode = Episode
              and then Harness_Of (S.Started.Origin) = Harness
            then
               return (Found => True, Value => S);
            end if;
         end loop;
         return (Found => False);
      end Session;

      --  How many of Turns were worked into the stand Before: those that a
      --  run read, and those before S wrote it itself.
      function Seen_Of
        (S      : Sleep_History.Episode;
         Turns  : Conversations.Turn_Vectors.Vector;
         Before : Experiences.Maybe_Experience) return Natural
      is
         Result : Natural := S.Stand_Steps;
      begin
         if Before.Found and then Before.Value.What.Source = Mine then
            while Result < Turns.Last_Index loop
               declare
                  At_Time : constant Unbounded_String :=
                    Conversations.Time_Of (Turns (Result + 1));
               begin
                  exit when At_Time = ""
                    or else
                      Experiences.Instant (At_Time)
                      > Experiences.Instant (Before.Value.Changed);
               end;
               Result := Result + 1;
            end loop;
         end if;
         return Result;
      end Seen_Of;

      --  The last of Turns after the first Seen that is not later than Before,
      --  or 0. There is one when another session wrote Before: this one was
      --  left open meanwhile, or the two take turns.
      function Older_Than
        (Before : Experiences.Maybe_Experience;
         Turns  : Conversations.Turn_Vectors.Vector;
         Seen   : Natural) return Natural is
      begin
         if Before.Found then
            for I in reverse Seen + 1 .. Turns.Last_Index loop
               declare
                  At_Time : constant Unbounded_String :=
                    Conversations.Time_Of (Turns (I));
               begin
                  if At_Time /= ""
                    and then
                      Experiences.Instant (At_Time)
                      <= Experiences.Instant (Before.Value.Changed)
                  then
                     return I;
                  end if;
               end;
            end loop;
         end if;
         return 0;
      end Older_Than;

      --  Asks for the stand after Turns and keeps it.
      function Carried_On
        (Topic  : Unbounded_String;
         Turns  : Conversations.Turn_Vectors.Vector;
         Seen   : Natural;
         Before : Experiences.Maybe_Experience) return Outcome
      is
         Old_Text  : constant String :=
           (if Before.Found then To_String (Before.Value.What.Text) else "");

         Last_Time : constant Unbounded_String :=
           Conversations.Time_Of (Turns.Last_Element);

         Older     : constant Natural := Older_Than (Before, Turns, Seen);

         Reply     : constant Models.Reply :=
           Asked.Ask
             (Prompts.Stand
                (Turns, Prompts.Last_Part (Turns, Seen), Seen,
                 To_String (Topic), Old_Text, Older));
         Answer    : Prompts.Stand_Answer;
      begin
         if not Reply.Succeeded then
            return Failure (Reply.Message);
         end if;
         Answer := Prompts.Read_Stand (To_String (Reply.Answer), Old_Text);
         if not Answer.Ok then
            return Failure ("the answer of the model holds no stand");
         end if;

         if Answer.Text /= "" then
            declare
               E       : Experiences.Experience;
               Id, Why : Unbounded_String;
            begin
               E.Kind := Experiences.Stand;
               E.What.Text := Answer.Text;
               E.What.Topic := Topic;
               --  Nobody has looked at a first one and said that it may come
               --  up elsewhere. A later one is as private as the one before.
               E.What.Is_Private := Topic /= General and then not Before.Found;
               E.What.Source := Mine;
               E.Made :=
                 (if Last_Time = "" then +Clock.Timestamp else Last_Time);
               --  Never back in time: the deep sleep replaces a stand that is
               --  older than the session it reads.
               E.Changed :=
                 (if Older = Turns.Last_Index then Before.Value.Changed
                  else E.Made);
               Store.Remember
                 (Root, E,
                  (if Before.Found then To_String (Before.Value.What.Id)
                   else ""),
                  Settings, Id, Why, By_Episode => False);
               if Why /= "" then
                  return Failure (Why);
               end if;
            end;
         end if;

         if not Store.Add
                  (Root,
                   [Entries.Item'
                      (Kind    => Entries.Stand_Read,
                       At_Time => +Clock.Timestamp,
                       Origin  => Origin_Of (Harness),
                       Episode => +Episode,
                       Topic   => Topic,
                       Count   => Natural (Turns.Length))])
         then
            return Failure ("the record cannot be written");
         end if;
         return
           (State   => (if Answer.Text = "" then Unchanged else Written),
            Problem => <>);
      end Carried_On;

      Not_Known : constant String := "the session is not known";

      Lock : Dir_Lock.Lock;
      S    : Episode_Options.Option := Session;
   begin
      if not S.Found then
         return Failure (Not_Known);
      end if;
      declare
         Path : constant String :=
           Store.Stand_Lock (Root, To_String (S.Value.Started.Topic));
      begin
         Dir_Lock.Acquire_With_Retry
           (Path, Store.Stand_Stale_After, Tries, Lock, Pause);
         if not Dir_Lock.Held (Lock) then
            return
              (if Ada.Directories.Exists (Path)
               then (State => Held, Problem => <>)
               else Failure ("the folder of the brain cannot be written"));
         end if;
      end;

      --  Another run of this session may have read on until the lock was free.
      S := Session;
      if not S.Found then
         return Failure (Not_Known);
      end if;
      declare
         Topic  : constant Unbounded_String := S.Value.Started.Topic;
         Text   : constant Transcript_Files.Maybe_Text :=
           Transcript_Files.Text_Of (S.Value.Started, Runner);
         Opened : constant Store.Opened := Store.Open (Root, Settings);
         Turns  : Conversations.Turn_Vectors.Vector;
         Before : Experiences.Maybe_Experience;
         Seen   : Natural;
      begin
         if not Text.Found then
            return Failure ("the transcript of the session cannot be read");
         elsif Opened.State = Store.Unreadable then
            return
              Failure
                ("the brain cannot be read; `synapse brain nap` builds it "
                 & "again");
         end if;
         Turns := Transcripts.Read (Harness, To_String (Text.Value));
         for E of Opened.Base.Experiences loop
            if E.Kind = Experiences.Stand and then E.What.Topic = Topic then
               Before := (Found => True, Value => E);
            end if;
         end loop;
         Seen := Seen_Of (S.Value, Turns, Before);
         return
           (if Conversations.Goes_On_After (Turns, Seen)
            then Carried_On (Topic, Turns, Seen, Before)
            else (State => Nothing_New, Problem => <>));
      end;
   exception
      when Error : others =>
         return
           Failure
             (Secrets.Redacted (Ada.Exceptions.Exception_Message (Error)));
   end Run;

end Synapse.Brain.Agents.Stand_Runs;
