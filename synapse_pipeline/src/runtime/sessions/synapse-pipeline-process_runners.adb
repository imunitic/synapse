with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Core.UTF8;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Support;

package body Synapse.Pipeline.Process_Runners is

   use Ada.Strings.Unbounded;
   use type Escalations.Reply_Kind;

   package Commands renames Harness_Commands;

   package Support renames Session_Support;

   package JSON renames Synapse.Core.JSON;

   package Optional_Text renames Synapse.Core.Optional_Text;

   LF : constant Character := Character'Val (10);

   function Failed_Session
     (Request : Sessions.Session_Request;
      Kind    : Failures.Failure_Kind;
      Message : String;
      Used    : Sessions.Usage_Report := (others => <>))
      return Sessions.Session_Result renames Support.Failed_Session;

   function With_Transcript
     (Item       : Sessions.Session_Result;
      Transcript : Optional_Text.Option)
      return Sessions.Session_Result renames Support.With_Transcript;

   --  The line a transcript gets before the process that continues the
   --  session with Message: a message of the run's own when From_Run, and
   --  otherwise a person's, which By gave for them when there is one.
   function Message_Line
     (Message : String; From_Run : Boolean; By : Optional_Text.Option)
      return String
   is
      use type JSON.Member_Array;

      Said : constant JSON.Member_Array :=
        [(Key  => To_Unbounded_String ("type"),
          Item =>
            JSON.Make_String
              (if From_Run then "synapse.message" else "synapse.answer")),
         (Key  => To_Unbounded_String ("text"),
          Item =>
            JSON.Make_String
              (if Message'Last < Positive'Last
                 and then Synapse.Core.UTF8.Is_Valid (Message)
               then Message else ""))];
      Giver : constant JSON.Member_Array :=
        (if By.Found
         then [1 => (Key  => To_Unbounded_String ("by"),
                     Item => JSON.Make_String (To_String (By.Value)))]
         else []);
   begin
      return JSON.To_String (JSON.Make_Object (Said & Giver)) & LF;
   end Message_Line;

   function Sum (A, B : Natural) return Natural is
     (if A > Natural'Last - B then Natural'Last else A + B);

   --  The usage of two processes of one session together.
   function Added (A, B : Sessions.Usage_Report) return Sessions.Usage_Report
   is (Reported        => A.Reported or else B.Reported,
       Input_Tokens    => Sum (A.Input_Tokens, B.Input_Tokens),
       Output_Tokens   => Sum (A.Output_Tokens, B.Output_Tokens),
       Elapsed_Seconds => Sum (A.Elapsed_Seconds, B.Elapsed_Seconds));

   function Level_Of (Step : Resolved.Step) return Permission_Levels.Level is
      Named : constant Permission_Levels.Level_Options.Option :=
        Permission_Levels.Of_Permissions (Step.Permissions);
   begin
      return (if Named.Found then Named.Value else Permission_Levels.Default);
   end Level_Of;

   procedure Go_On_With
     (R : in out Process_Runner; Id : String; Wait : Waits.Wait)
   is
      use type Waits.Wait_Kind;

      --  The request the session was run for, as far as its transcript's
      --  name goes.
      Request : Sessions.Session_Request;
   begin
      Request.Step.Name := Wait.Step;
      Request.Visit := Wait.Visit;
      Request.Attempt := Wait.Attempt;
      R.Has_Last := True;
      R.Last_Step := Wait.Step;
      R.Last_Visit := Wait.Visit;
      R.Last_Attempt := Wait.Attempt;
      R.Last_Session := Wait.Session.Value;
      R.Last_Day := Wait.Day;
      declare
         Kept : constant File_System.Maybe_Content :=
           R.Files.Read_All
             (R.Registry.Transcript_Path
                (Id, Support.Transcript_Name (Request)));
      begin
         R.Last_Kept :=
           (if Kept.Found then Kept.Value else Null_Unbounded_String);
      end;
      if Wait.Kind = Waits.Question then
         R.Pending := Waits.Wait_Options.Of_Value (Wait);
      else
         R.Pending := Waits.Wait_Options.None;
      end if;
   end Go_On_With;

   overriding
   function Run_Session
     (R       : in out Process_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result
   is
      Step      : Resolved.Step renames Request.Step;
      Harness   : constant Harnesses.Harness_Kind := Step.Harness;
      Adapter   : constant not null access constant Commands.Headless'Class :=
        Commands.For_Harness (Harness);
      May_Ask   : constant Boolean := R.Escalation /= null;
      Keeps     : constant Boolean := May_Ask or else R.Keeps_Sessions;
      Id        : constant String := To_String (Request.Execution_Id);
      Name      : constant String := Support.Transcript_Name (Request);

      --  What the session asks again before any process, if anything.
      Pending   : constant Waits.Wait_Options.Option := R.Pending;

      --  The instructions, the answer to what is asked again, or the end of
      --  the wait for a quota continue the runner's last session, which was of
      --  the same step, visit and attempt.
      Continues : constant Boolean :=
        (if Request.After_Quota
         then Keeps
         else
           May_Ask
           and then (Request.Instructions.Found or else Pending.Found))
        and then R.Has_Last
        and then R.Last_Step = Step.Name
        and then R.Last_Visit = Request.Visit
        and then R.Last_Attempt = Request.Attempt
        and then Length (R.Last_Session) > 0;
      Asks_Again : constant Boolean :=
        Continues
        and then not Request.After_Quota
        and then not Request.Instructions.Found;

      --  The id a new kept session is given, for a harness that takes one;
      --  the others give their own, and until then there is none.
      Drawn     : constant String :=
        (if Keeps and then not Continues
           and then Synapse.Core.Harnesses.Descriptor_Of (Harness)
                      .Can.Caller_Session_Id
         then Support.New_Id else "");

      --  The harness's id for the session, once it is known.
      Session   : Unbounded_String :=
        (if Continues then R.Last_Session else To_Unbounded_String (Drawn));

      --  The local date the session started on.
      Day       : constant Unbounded_String :=
        (if Continues then R.Last_Day
         else To_Unbounded_String (Support.Today));

      --  The session's transcript so far, and where it was last kept.
      Kept      : Unbounded_String :=
        (if Continues then R.Last_Kept else Null_Unbounded_String);
      Saved     : Optional_Text.Option := Optional_Text.None;

      --  How long the session's processes took together, and what they
      --  reported. It is for the usage only: each process after the first
      --  follows an answer, and the time limit starts over with that.
      Used      : Duration := 0.0;
      Total     : Sessions.Usage_Report;

      --  Whether the next process continues the session, the message it
      --  continues with and who gave that for the person, if someone did.
      Resumed   : Boolean := Continues;
      Message   : Unbounded_String :=
        (if Request.After_Quota then To_Unbounded_String (Quota_Message)
         elsif Request.Instructions.Found then Request.Instructions.Value
         else Null_Unbounded_String);

      --  Whether Message is the run's own and not a person's.
      From_Run  : Boolean := Request.After_Quota;

      --  Given_By and Made start from a function and not from a conditional
      --  expression: GNAT 16.1.0 gives a variable that starts from one the
      --  discriminant of that value for good, and a later assignment of a
      --  value with another discriminant then fails its check.
      function First_Given_By return Optional_Text.Option is
        (if Continues and then not Request.After_Quota then R.Instructed_By
         else Optional_Text.None);

      --  What is asked again has no message yet: its answer makes the command
      --  anew.
      function First_Command return Commands.Command_Results.Result is
        (if Continues
         then Adapter.Resume
                (Step, To_String (Session), To_String (Message),
                 May_Ask => May_Ask)
         elsif Keeps
         then Adapter.Build
                (Step,
                 Support.Prompt_Of
                   (Request,
                    Answering =>
                      (if May_Ask then Prompts.By_Question
                       else Prompts.Nobody)),
                 (Kept    => True,
                  Session => To_Unbounded_String (Drawn),
                  May_Ask => May_Ask))
         else Adapter.Build
                (Step,
                 Support.Prompt_Of (Request, Answering => Prompts.Nobody),
                 Commands.Throwaway));

      Given_By  : Optional_Text.Option := First_Given_By;
      Made      : Commands.Command_Results.Result := First_Command;

      --  The failure of the session, with its transcript and usage so far.
      function Failed (Kind : Failures.Failure_Kind; Text : String)
         return Sessions.Session_Result is
        (With_Transcript (Failed_Session (Request, Kind, Text, Total), Saved));

      --  Keeps the session as the one a later request would continue.
      procedure Remember is
      begin
         if Keeps then
            R.Has_Last := True;
            R.Last_Step := Step.Name;
            R.Last_Visit := Request.Visit;
            R.Last_Attempt := Request.Attempt;
            R.Last_Session := Session;
            R.Last_Day := Day;
            R.Last_Kept := Kept;
         end if;
      end Remember;

      --  What a person is asked, with Question, about the session.
      function Wait_For
        (Kind : Waits.Wait_Kind; Question : Unbounded_String)
         return Waits.Wait is
        (Kind        => Kind,
         Step        => Step.Name,
         Visit       => Request.Visit,
         Attempt     => Request.Attempt,
         Question    => Question,
         Harness     => Harness,
         Permissions => Level_Of (Step),
         Model       => Step.Model,
         Effort      => Step.Effort,
         Session     =>
           (if Length (Session) > 0
            then Optional_Text.Of_Value (Session)
            else Optional_Text.None),
         Directory   => Request.Settings.Working_Directory,
         Home        => R.Home,
         Day         => Day,
         Since       => Null_Unbounded_String);

      --  The session is continued with Reply, the person's answer.
      procedure Resume_With (Reply : Escalations.Reply)
      is
      begin
         Resumed := True;
         From_Run := False;
         Given_By := Reply.By;
         Message := To_Unbounded_String
           (Prompts.Answer_Text (To_String (Reply.Text), Reply.By));
         Made := Adapter.Resume
           (Step, To_String (Session), To_String (Message), May_Ask => True);
      end Resume_With;

      --  The failure of a session whose question nobody answered.
      function Nobody_Answered return Sessions.Session_Result is
        (Failed
           (Failures.Unanswered,
            "nobody answered the question of step " & To_String (Step.Name)
            & " within the wait limit"));

      --  How the session ended, once Put_To_Person says that it did.
      Outcome   : Sessions.Session_Result;

      --  Puts Question to the person. When they answer it, Resumed is True
      --  and Made continues the session with the answer. Otherwise Resumed is
      --  False and the session has ended with Outcome: the result of a turn
      --  they ended in an attached terminal, or a failure.
      procedure Put_To_Person (Question : Unbounded_String) is
         Wait : constant Waits.Wait := Wait_For (Waits.Question, Question);
      begin
         Resumed := False;
         loop
            declare
               Reply : constant Escalations.Reply := R.Escalation.Ask (Wait);
            begin
               case Reply.Kind is
                  when Escalations.Answered =>
                     Resume_With (Reply);
                     return;
                  when Escalations.Final =>
                     declare
                        Checked : constant Support.Checked_Result :=
                          Support.Result_Of (Request, To_String (Reply.Said));
                     begin
                        if Checked.Valid then
                           R.Escalation.Result_Taken;
                           Outcome := Sessions.Success
                             (Checked.Result, Total, Saved);
                           return;
                        end if;
                        R.Escalation.Not_A_Result
                          (To_String (Checked.Reason));
                     end;
                  when Escalations.Unanswered =>
                     Outcome := Nobody_Answered;
                     return;
                  when Escalations.Took =>
                     Outcome := Failed
                       (Failures.Execution_Error,
                        "the question of step " & To_String (Step.Name)
                        & " was answered as an edge is, which a question "
                        & "cannot be");
                     return;
                  when Escalations.Not_Yet =>
                     null;  --  Ask never says so.
               end case;
            end;
         end loop;
      end Put_To_Person;
   begin
      R.Pending := Waits.Wait_Options.None;
      if Asks_Again then
         if Id /= "" then
            Saved := Optional_Text.Of_Value
              (To_Unbounded_String (R.Registry.Transcript_Path (Id, Name)));
         end if;
         Put_To_Person (Pending.Value.Question);
         if not Resumed then
            return Outcome;
         end if;
      end if;
      loop
         if not Commands.Command_Results.Is_Success (Made) then
            return Failed
              (Failures.Execution_Error,
               To_String (Commands.Command_Results.Error (Made)));
         end if;
         declare
            Command : constant Commands.Command :=
              Commands.Command_Results.Value (Made);
            Asked   : Session_Process.Process_Request;
            Began   : Ada.Calendar.Time;

            --  Holds the process to the session's limits; each process has
            --  its own.
            Watch   : aliased Session_Watches.Session_Watch :=
              Session_Watches.Watching
                (Harness         => Harness,
                 Idle_Seconds    => Request.Idle_Seconds,
                 Command_Seconds => Request.Command_Seconds,
                 Timeout_Seconds => Request.Timeout_Seconds,
                 Clock           => R.Clock,
                 Escalation      => R.Escalation,
                 About           =>
                   Wait_For (Waits.Command, Null_Unbounded_String),
                 Times           => R.Times,
                 Files           => R.Files,
                 Listener        => R.Listener);
         begin
            Asked.Program := Command.Program;
            Asked.Arguments := Command.Arguments;
            Asked.Environment := Command.Environment;
            Asked.Standard_Input := Command.Standard_Input;
            Asked.Directory := Request.Settings.Working_Directory;
            --  The watch has the limits, so the process has none of its own.
            Asked.Timeout_Seconds := Positive'Last;
            Asked.Watch := Watch'Unchecked_Access;
            Support.Add_Settings (Asked.Environment, Request.Settings);

            if Resumed then
               --  The message the session continues with goes into the
               --  transcript, on a line of its own, and the process adds to
               --  it.
               declare
                  Line : constant String :=
                    (if Length (Kept) > 0
                       and then Element (Kept, Length (Kept)) /= LF
                     then [1 => LF] else "")
                    & Message_Line
                        (To_String (Message), From_Run, Given_By);
               begin
                  Append (Kept, Line);
                  if Id /= ""
                    and then R.Registry.Append_Transcript (Id, Name, Line)
                  then
                     Asked.Output_Path :=
                       To_Unbounded_String
                         (R.Registry.Transcript_Path (Id, Name));
                     Asked.Append_Output := True;
                  end if;
               end;
            else
               Asked.Output_Path := To_Unbounded_String
                 (Support.Begin_Transcript (R.Registry.all, Request));
            end if;

            Began := Ada.Calendar.Clock;
            declare
               Ended : constant Session_Process.Process_Outcome :=
                 R.Process.Run (Asked);
               Taken : constant Duration :=
                 Duration'Max
                   (Ada.Calendar."-" (Ada.Calendar.Clock, Began), 0.0);
            begin
               Watch.Finish;
               Used := Used + Taken;
               if Ended.Started then
                  Append (Kept, Ended.Output);
                  Saved := Support.Keep_Transcript
                    (R.Registry.all, Request, To_String (Kept));
               end if;
               if not Ended.Started then
                  return Failed
                    (Failures.Execution_Error,
                     "cannot run " & Harnesses.Name_Of (Harness) & ": "
                     & To_String (Ended.Problem));
               elsif Ended.Stopped
                 and then Watch.Reply_Of.Kind = Escalations.Unanswered
               then
                  return Nobody_Answered;
               elsif Ended.Stopped
                 and then Watch.Reply_Of.Kind /= Escalations.Answered
               then
                  return Failed
                    (Failures.Execution_Error,
                     Watch.Why_Stopped (To_String (Kept)));
               end if;
               declare
                  Said : Commands.Reply := Adapter.Interpret (Ended);
               begin
                  Said.Usage.Elapsed_Seconds := 0;
                  Total := Added (Total, Said.Usage);
                  Total.Elapsed_Seconds := Natural (Used);
                  if Length (Said.Session) > 0 then
                     Session := Said.Session;
                  end if;
                  Remember;
                  if Ended.Stopped then
                     --  The person had a command stopped and said what to do
                     --  instead, which only a session with an id can be told.
                     if Length (Session) = 0 then
                        return Failed
                          (Failures.Execution_Error,
                           Watch.Why_Stopped (To_String (Kept)));
                     end if;
                     Resume_With (Watch.Reply_Of);
                  elsif not Said.Succeeded then
                     Said.Failure.Step := Step.Name;
                     if Step.Effort.Found then
                        Append
                          (Said.Failure.Message,
                           " (effort: " & To_String (Step.Effort.Value)
                           & ")");
                     end if;
                     return Sessions.Failed (Said.Failure, Total, Saved);
                  else
                     declare
                        Answer   : constant String :=
                          Support.Unfenced (To_String (Said.Answer));
                        Question : constant Optional_Text.Option :=
                          (if May_Ask then Envelopes.Question_Of (Answer)
                           else Optional_Text.None);
                     begin
                        if not Question.Found then
                           declare
                              Checked : constant Envelopes.Envelope_Results
                                .Result := Envelopes.Parse (Answer);
                           begin
                              if Envelopes.Envelope_Results.Is_Success
                                   (Checked)
                              then
                                 return Sessions.Success
                                   (Envelopes.Envelope_Results.Value
                                      (Checked),
                                    Total, Saved);
                              end if;
                              return Failed
                                (Failures.Result_Contract_Failure,
                                 To_String
                                   (Envelopes.Envelope_Results.Error
                                      (Checked)));
                           end;
                        end if;

                        --  The agent asked: the person's answer continues the
                        --  session, or a turn they ended in an attached
                        --  terminal is the result.
                        Put_To_Person (Question.Value);
                        if not Resumed then
                           return Outcome;
                        end if;
                     end;
                  end if;
               end;
            end;
         end;
      end loop;
   end Run_Session;

end Synapse.Pipeline.Process_Runners;
