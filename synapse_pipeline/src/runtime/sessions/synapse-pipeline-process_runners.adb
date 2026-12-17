with Ada.Calendar;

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
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Process_Runners is

   use Ada.Strings.Unbounded;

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
   --  session with Message, which By gave when there is one.
   function Answer_Line
     (Message : String; By : Optional_Text.Option) return String
   is
      use type JSON.Member_Array;

      Said : constant JSON.Member_Array :=
        [(Key  => To_Unbounded_String ("type"),
          Item => JSON.Make_String ("synapse.answer")),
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
   end Answer_Line;

   function Sum (A, B : Natural) return Natural is
     (if A > Natural'Last - B then Natural'Last else A + B);

   --  The usage of two processes of one session together.
   function Added (A, B : Sessions.Usage_Report) return Sessions.Usage_Report
   is (Reported        => A.Reported or else B.Reported,
       Input_Tokens    => Sum (A.Input_Tokens, B.Input_Tokens),
       Output_Tokens   => Sum (A.Output_Tokens, B.Output_Tokens),
       Elapsed_Seconds => Sum (A.Elapsed_Seconds, B.Elapsed_Seconds));

   --  The whole seconds in Span.
   function Whole_Seconds (Span : Duration) return Natural is
     (if Span < 1.0 then 0
      else Natural (Long_Float'Floor (Long_Float (Span))));

   function Level_Of (Step : Resolved.Step) return Permission_Levels.Level is
      Named : constant Permission_Levels.Level_Options.Option :=
        Permission_Levels.Of_Permissions (Step.Permissions);
   begin
      return (if Named.Found then Named.Value else Permission_Levels.Default);
   end Level_Of;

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
      Id        : constant String := To_String (Request.Execution_Id);
      Name      : constant String := Support.Transcript_Name (Request);

      --  The instructions continue the runner's last session, which was of
      --  the same step, visit and attempt.
      Continues : constant Boolean :=
        May_Ask
        and then Request.Instructions.Found
        and then R.Has_Last
        and then R.Last_Step = Step.Name
        and then R.Last_Visit = Request.Visit
        and then R.Last_Attempt = Request.Attempt
        and then Length (R.Last_Session) > 0;

      --  The id a new kept session is given; Claude takes it, the other
      --  harnesses give their own.
      Drawn     : constant String :=
        (if May_Ask and then not Continues then Support.New_Id else "");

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
      --  reported.
      Used      : Duration := 0.0;
      Total     : Sessions.Usage_Report;

      --  Whether the next process continues the session, the message it
      --  continues with and who gave that for the person, if someone did.
      Resumed   : Boolean := Continues;
      Message   : Unbounded_String :=
        (if Continues then Request.Instructions.Value
         else Null_Unbounded_String);

      --  Given_By and Made start from a function and not from a conditional
      --  expression: GNAT 16.1.0 gives a variable that starts from one the
      --  discriminant of that value for good, and a later assignment of a
      --  value with another discriminant then fails its check.
      function First_Given_By return Optional_Text.Option is
        (if Continues then R.Instructed_By else Optional_Text.None);

      function First_Command return Commands.Command_Results.Result is
        (if Continues
         then Adapter.Resume
                (Step, To_String (Session), To_String (Message),
                 May_Ask => True)
         elsif May_Ask
         then Adapter.Build
                (Step,
                 Support.Prompt_Of (Request, Answering => Prompts.By_Question),
                 (Kept    => True,
                  Session => To_Unbounded_String (Drawn),
                  May_Ask => True))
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

      --  Keeps the session as the one instructions would continue.
      procedure Remember is
      begin
         if May_Ask then
            R.Has_Last := True;
            R.Last_Step := Step.Name;
            R.Last_Visit := Request.Visit;
            R.Last_Attempt := Request.Attempt;
            R.Last_Session := Session;
            R.Last_Day := Day;
            R.Last_Kept := Kept;
         end if;
      end Remember;
   begin
      loop
         if not Commands.Command_Results.Is_Success (Made) then
            return Failed
              (Failures.Execution_Error,
               To_String (Commands.Command_Results.Error (Made)));
         end if;
         declare
            Command : constant Commands.Command :=
              Commands.Command_Results.Value (Made);
            Spent   : constant Natural := Whole_Seconds (Used);
            Asked   : Session_Process.Process_Request;
            Began   : Ada.Calendar.Time;
         begin
            if Spent >= Request.Timeout_Seconds then
               return Failed
                 (Failures.Execution_Error,
                  "timed out after" & Positive'Image (Request.Timeout_Seconds)
                  & " seconds");
            end if;
            Asked.Program := Command.Program;
            Asked.Arguments := Command.Arguments;
            Asked.Environment := Command.Environment;
            Asked.Standard_Input := Command.Standard_Input;
            Asked.Directory := Request.Settings.Working_Directory;
            Asked.Timeout_Seconds := Request.Timeout_Seconds - Spent;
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
                    & Answer_Line (To_String (Message), Given_By);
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
               elsif Ended.Timed_Out then
                  return Failed
                    (Failures.Execution_Error,
                     "timed out after"
                     & Positive'Image (Request.Timeout_Seconds)
                     & " seconds");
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
                  if not Said.Succeeded then
                     Said.Failure.Step := Step.Name;
                     if Step.Effort.Found then
                        Append
                          (Said.Failure.Message,
                           " (effort: " & To_String (Step.Effort.Value)
                           & ")");
                     end if;
                     return Sessions.Failed (Said.Failure, Total, Saved);
                  end if;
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
                           if Envelopes.Envelope_Results.Is_Success (Checked)
                           then
                              return Sessions.Success
                                (Envelopes.Envelope_Results.Value (Checked),
                                 Total, Saved);
                           end if;
                           return Failed
                             (Failures.Result_Contract_Failure,
                              To_String
                                (Envelopes.Envelope_Results.Error (Checked)));
                        end;
                     end if;

                     --  The agent asked: the person's answer continues the
                     --  session, or a turn they ended in an attached terminal
                     --  is the result.
                     declare
                        Wait : constant Waits.Wait :=
                          (Kind        => Waits.Question,
                           Step        => Step.Name,
                           Visit       => Request.Visit,
                           Attempt     => Request.Attempt,
                           Question    => Question.Value,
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
                     begin
                        loop
                           declare
                              Reply : constant Escalations.Reply :=
                                R.Escalation.Ask (Wait);
                           begin
                              case Reply.Kind is
                                 when Escalations.Answered =>
                                    Resumed := True;
                                    Given_By := Reply.By;
                                    Message := To_Unbounded_String
                                      (Prompts.Answer_Text
                                         (To_String (Reply.Text), Reply.By));
                                    Made := Adapter.Resume
                                      (Step, To_String (Session),
                                       To_String (Message),
                                       May_Ask => True);
                                    exit;
                                 when Escalations.Final =>
                                    declare
                                       Checked : constant Support
                                         .Checked_Result :=
                                           Support.Result_Of
                                             (Request,
                                              To_String (Reply.Said));
                                    begin
                                       if Checked.Valid then
                                          R.Escalation.Result_Taken;
                                          return Sessions.Success
                                            (Checked.Result, Total, Saved);
                                       end if;
                                       R.Escalation.Not_A_Result
                                         (To_String (Checked.Reason));
                                    end;
                                 when Escalations.Unanswered =>
                                    return Failed
                                      (Failures.Unanswered,
                                       "nobody answered the question of "
                                       & "step " & To_String (Step.Name)
                                       & " within the wait limit");
                                 when Escalations.Took =>
                                    return Failed
                                      (Failures.Execution_Error,
                                       "the question of step "
                                       & To_String (Step.Name)
                                       & " was answered as an edge is, "
                                       & "which a question cannot be");
                              end case;
                           end;
                        end loop;
                     end;
                  end;
               end;
            end;
         end;
      end loop;
   end Run_Session;

end Synapse.Pipeline.Process_Runners;
