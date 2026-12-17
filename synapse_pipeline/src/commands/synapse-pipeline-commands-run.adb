with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Definition_Copies;
with Synapse.Pipeline.Descriptions;
with Synapse.Pipeline.Engine;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Id_Claims;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Inspectors;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Interactive_Runners;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Process_Runners;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Record_Escalations;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Recording_Observers;
with Synapse.Pipeline.Recording_Runners;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Scripted_Runners;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Session_Support;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Waits;
with Synapse.Ports.Console;
with Synapse.Pipeline.Commands.Children;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Progress;
with Synapse.Pipeline.Commands.Questions;
with Synapse.Pipeline.Commands.Usage;

package body Synapse.Pipeline.Commands.Run is

   use Ada.Strings.Unbounded;
   use type Loading.Flag_Status;
   use type Configs.Runner_Kind;
   use type States.Run_Status;
   use type Synapse.Core.JSON.Kind;
   use type Escalations.Reply_Kind;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Run_Help);

   --  How often a run that is paused reads whether it may go on.
   Pause_Poll : constant Duration := 1.0;

   --  What a finished step's result says its outcome was.
   function Outcome_Of (Item : States.State) return String is
     (if JSON.Kind_Of (Item.Previous_Output) = JSON.JSON_Object
        and then JSON.Has_Member (Item.Previous_Output, "outcome")
      then JSON.As_String (JSON.Member_Value (Item.Previous_Output, "outcome"))
      else "");

   function Cause_Of (Item : States.State) return String is
     ("step " & To_String (Item.Failure.Step) & " failed: "
      & Failures.Name_Of (Item.Failure.Kind) & ": "
      & To_String (Item.Failure.Message)
      & (if Item.Failure.Reset.Found
         then " (resets at " & To_String (Item.Failure.Reset.Value) & ")"
         else ""));

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   --  N as text, without the leading space, as file names in a record use it.
   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   --  The whole number Text writes, Natural'Last when it is too large to
   --  hold, and 0 when Text is not one.
   function Whole_Number (Text : String) return Natural is
      Value : Natural := 0;
   begin
      if Text'Length = 0 then
         return 0;
      end if;
      for C of Text loop
         if C not in '0' .. '9' then
            return 0;
         end if;
      end loop;
      if Text'Length > 9 then
         return Natural'Last;
      end if;
      for C of Text loop
         Value := Value * 10 + (Character'Pos (C) - Character'Pos ('0'));
      end loop;
      return Value;
   end Whole_Number;

   --  Whether Text is a step's name: a letter, then letters, digits and
   --  underscores.
   function Is_Step_Name (Text : String) return Boolean is
   begin
      if Text'Length = 0
        or else Text (Text'First) not in 'A' .. 'Z' | 'a' .. 'z'
      then
         return False;
      end if;
      for C of Text loop
         if C not in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' then
            return False;
         end if;
      end loop;
      return True;
   end Is_Step_Name;

   --  The parent a `--parent <execution-id>/<step>/<visit>` names; Ok is
   --  False when Text is not one.
   procedure Parse_Parent
     (Text : String; Parent : out Inspection.Parent_Link; Ok : out Boolean)
   is
      First_Slash : constant Natural := Ada.Strings.Fixed.Index (Text, "/");
      Last_Slash  : constant Natural :=
        Ada.Strings.Fixed.Index (Text, "/", Ada.Strings.Backward);
   begin
      Parent := (others => <>);
      Ok := False;
      if First_Slash = 0 or else Last_Slash = First_Slash then
         return;
      end if;
      declare
         Id    : constant String := Text (Text'First .. First_Slash - 1);
         Step  : constant String := Text (First_Slash + 1 .. Last_Slash - 1);
         Visit : constant Natural :=
           Whole_Number (Text (Last_Slash + 1 .. Text'Last));
      begin
         if Id_Claims.Is_Valid (Id) and then Is_Step_Name (Step)
           and then Visit > 0
         then
            Parent :=
              (Execution => To_Unbounded_String (Id),
               Step      => To_Unbounded_String (Step),
               Visit     => Visit);
            Ok := True;
         end if;
      end;
   end Parse_Parent;

   --  Whether the step called Name runs a pipeline.
   function Runs_Pipeline
     (Pipeline : Resolved.Pipeline; Name : String) return Boolean is
   begin
      for Item of Pipeline.Steps loop
         if To_String (Item.Name) = Name then
            return Resolved.Runs_Child (Item);
         end if;
      end loop;
      return False;
   end Runs_Pipeline;

   --  The step called Name, as Pipeline resolved it; Found is False when
   --  the pipeline has none.
   procedure Find_Step
     (Pipeline : Resolved.Pipeline;
      Name     : String;
      Item     : out Resolved.Step;
      Found    : out Boolean) is
   begin
      Found := False;
      for Each of Pipeline.Steps loop
         if To_String (Each.Name) = Name then
            Item := Each;
            Found := True;
            return;
         end if;
      end loop;
   end Find_Step;

   --  The permission level Item runs with.
   function Level_Of (Item : Resolved.Step) return Permission_Levels.Level is
      Named : constant Permission_Levels.Level_Options.Option :=
        Permission_Levels.Of_Permissions (Item.Permissions);
   begin
      return (if Named.Found then Named.Value else Permission_Levels.Default);
   end Level_Of;

   --  Text without its last line, the one where a person at the terminal
   --  types: what a person who answers elsewhere is shown.
   function Without_Prompt (Text : String) return String is
      Last : constant Natural :=
        Ada.Strings.Fixed.Index (Text, [LF], Ada.Strings.Backward);
   begin
      return (if Last = 0 then Text else Text (Text'First .. Last - 1));
   end Without_Prompt;

   --  The escalation a runner is made with before the run's record exists:
   --  each call is handed to Target, the run's own escalation, which is set
   --  once the run has started. With no Target, nobody answers.
   type Deferred_Escalation is limited new Escalations.Escalation with record
      Target : access Escalations.Escalation'Class;
   end record;

   overriding
   function Ask
     (E : in out Deferred_Escalation; Wait : Waits.Wait)
      return Escalations.Reply;

   overriding
   procedure Not_A_Result (E : in out Deferred_Escalation; Reason : String);

   overriding
   procedure Result_Taken (E : in out Deferred_Escalation);

   overriding
   function Ask
     (E : in out Deferred_Escalation; Wait : Waits.Wait)
      return Escalations.Reply is
   begin
      if E.Target = null then
         return (Kind => Escalations.Unanswered, others => <>);
      end if;
      return E.Target.Ask (Wait);
   end Ask;

   overriding
   procedure Not_A_Result (E : in out Deferred_Escalation; Reason : String)
   is
   begin
      if E.Target /= null then
         E.Target.Not_A_Result (Reason);
      end if;
   end Not_A_Result;

   overriding
   procedure Result_Taken (E : in out Deferred_Escalation) is
   begin
      if E.Target /= null then
         E.Target.Result_Taken;
      end if;
   end Result_Taken;

   --  The id the run takes, made a directory of the registry when the work
   --  directory is known and there is a free id to be had. Wanted is the id
   --  that was asked for, or empty to have one drawn; an id that was asked for
   --  is never replaced by another, and Refusal says why the run cannot go on
   --  when it could not be had.
   type Claiming is record
      Claimed : Id_Claims.Claim;
      Refusal : Unbounded_String;
   end record;

   function Claim_Id
     (Env : Environment; Settings : Configs.Config; Wanted : String)
      return Claiming
   is
   begin
      if Length (Settings.Records_Root) = 0 then
         if Wanted /= "" then
            return
              (Claimed => <>,
               Refusal =>
                 To_Unbounded_String
                   ("--id needs a work directory; set "
                    & Configs.Work_Dir_Key));
         end if;
         return
           (Claimed =>
              (Id => To_Unbounded_String (Inspectors.New_Id),
               Registered => False),
            Refusal => Null_Unbounded_String);
      end if;
      Env.Registry.Open (To_String (Settings.Records_Root));
      if Wanted = "" then
         return
           (Claimed =>
              Id_Claims.Take (Env.Registry.all, Inspectors.New_Id'Access),
            Refusal => Null_Unbounded_String);
      end if;
      case Id_Claims.Take_Named (Env.Registry.all, Wanted) is
         when Id_Claims.Named_Claimed =>
            return
              (Claimed =>
                 (Id => To_Unbounded_String (Wanted), Registered => True),
               Refusal => Null_Unbounded_String);

         when Id_Claims.Named_Taken =>
            return
              (Claimed => <>,
               Refusal =>
                 To_Unbounded_String
                   ("execution " & Wanted & " already exists"));

         when Id_Claims.Named_Failed =>
            return
              (Claimed => <>,
               Refusal =>
                 To_Unbounded_String
                   ("the record of execution " & Wanted
                    & " could not be made"));
      end case;
   end Claim_Id;

   --  Puts the warnings of the run's sessions on standard error.
   type Error_Warnings
     (Console : not null access Synapse.Ports.Console.Console'Class)
   is limited new Recording_Runners.Warning_Sink with null record;

   overriding
   procedure Warn (S : in out Error_Warnings; Message : String);

   overriding
   procedure Warn (S : in out Error_Warnings; Message : String) is
   begin
      S.Console.Write_Err ("warning: " & Message & LF);
   end Warn;

   --  Runs the pipeline from its first step with Runner, and says how it
   --  ended. While it goes on, the run can be asked about from outside, where
   --  the transport can listen; whether it can never changes the run.
   function Run_Claimed
     (Env      : Environment;
      Pipeline : Resolved.Pipeline;
      Settings : Configs.Config;
      Input    : JSON.Value;
      Copies   : Definition_Copies.Copy_Vectors.Vector;
      Claimed  : Id_Claims.Claim;
      Runner   : in out Session_Runner.Runner'Class;
      Selection : Selections.Selection;
      Parent   : Inspection.Parent_Link;
      Depth    : Positive;
      Attended : access Interactive_Runners.Interactive_Runner := null;
      Deferred : access Deferred_Escalation := null;
      Wait_Limit : Duration := Record_Escalations.Forever)
      return Exit_Code
   is
      Run     : States.State := States.Initial (Pipeline, Input);
      Context : aliased Contexts.Execution_Context;
      Id      : constant String := To_String (Claimed.Id);
      Recorder : aliased Recorders.Recorder
        (Context'Access, Env.Registry, Env.Clock);
      Recording : Recording_Runners.Recording_Runner
        (Runner'Access, Recorder'Access, Env.Trees);
      Observer  : aliased Recording_Observers.Recording_Observer
        (Recorder'Access);
      Warnings  : aliased Error_Warnings (Env.Console);
      --  The environment the child runs are started from: this one, held
      --  where the child runner can point at it.
      Child_Env : aliased Environment :=
        (Console   => Env.Console, Vars => Env.Vars, Runner => Env.Runner,
         Clock     => Env.Clock, Files => Env.Files,
         Inspector => Env.Inspector, Sessions => Env.Sessions,
         Registry  => Env.Registry, Terminal => Env.Terminal,
         Trees     => Env.Trees, Argv0 => Env.Argv0);
      Child_Runner : aliased Children.Runner
        (Child_Env'Access, Recorder'Access);

      --  Who answers the run's steps: the person at its terminal, a person
      --  reached through its record, or nobody.
      Answering : constant Prompts.Answer_Mode :=
        (if Attended /= null then Prompts.In_Terminal
         elsif Deferred /= null then Prompts.By_Question
         else Prompts.Nobody);

      --  The run's progress, for a run without a terminal.
      Printer    : aliased Progress.Printer (Child_Env'Access);

      --  How a run that asks by question reaches a person.
      Escalation : aliased Record_Escalations.Record_Escalation
        (Recorder'Access, Env.Registry, Env.Files, Env.Sessions, Env.Clock);

      --  Text, a line of the run's progress, to standard error.
      procedure Tell (Text : String) is
      begin
         if Attended = null then
            Printer.Line (Text);
         else
            Complain (Env, Text);
         end if;
      end Tell;

      --  Answers what the run asks after Step, which was run from Before,
      --  until it asks nothing. An interactive run waits for the person at
      --  its terminal, with the run said to be waiting for them. A run that
      --  asks by question waits for an edge with Ask through its escalation
      --  (see Record_Escalations), as long as it takes or until its wait
      --  limit. Any other run answers at once, and nobody is read from: no
      --  to an extension, and an edge with Ask is taken without a question
      --  recorded; an extension is answered no at once in a run that asks
      --  by question too. On an edge with Ask the person can instead give the
      --  step instructions: its session goes on in the same visit,
      --  Keep_Output keeps the result it ends with, and the run is routed on
      --  that result. A person attached to the step's session can give its
      --  result there instead.
      procedure Answer_Questions
        (Step        : String;
         Before      : States.State;
         Keep_Output : not null access procedure)
      is
         use type JSON.Member_Array;
      begin
         while Run.Status = States.Asking loop
            declare
               Asked : constant JSON.Member_Array :=
                 States.Question_Members (Run.Asked);

               procedure Record_Asked is
               begin
                  Recorder.Record_Event
                    ("edge.asked", Step, JSON.Make_Object (Asked));
               end Record_Asked;

               --  Records Answer, and By, who gave it, when there is one.
               procedure Record_Answered
                 (Answer : JSON.Member_Array;
                  By     : Synapse.Core.Optional_Text.Option :=
                    Synapse.Core.Optional_Text.None)
               is
                  Giver : constant JSON.Member_Array :=
                    (if By.Found
                     then [1 => Member
                                  ("by",
                                   JSON.Make_String (To_String (By.Value)))]
                     else []);
               begin
                  Recorder.Record_Event
                    ("edge.answered", Step,
                     JSON.Make_Object (Asked & Answer & Giver));
               end Record_Answered;

               --  Tells a runner that keeps sessions who gives the
               --  instructions of the next request, for its transcript.
               procedure Instructed_By
                 (By : Synapse.Core.Optional_Text.Option) is
               begin
                  if Runner in Process_Runners.Process_Runner'Class then
                     Process_Runners.Process_Runner'Class (Runner)
                       .Instructed_By := By;
                  end if;
               end Instructed_By;

               --  Records Text as the instructions for the step, given by the
               --  person or by By for them, and goes on with its session with
               --  them.
               procedure Continue_With
                 (Text : String;
                  By   : Synapse.Core.Optional_Text.Option :=
                    Synapse.Core.Optional_Text.None) is
               begin
                  Record_Answered
                    ([Member ("answer", JSON.Make_String ("instructions")),
                      Member ("instructions", JSON.Make_String (Text))],
                     By);
                  Instructed_By (By);
                  Run := Engine.Continue_Step
                    (Pipeline, Run, Before, Prompts.Answer_Text (Text, By),
                     Recording.Last_Attempt, Settings, Recording,
                     Child    =>
                       (if Runs_Pipeline (Pipeline, Step)
                        then
                          (Present => True,
                           Ended   => Child_Runner.Last)
                        else (Present => False)),
                     Children => Child_Runner'Access);
                  Instructed_By (Synapse.Core.Optional_Text.None);
                  if Run.Status /= States.Failed then
                     Keep_Output.all;
                  end if;
               end Continue_With;

               --  The step's session the runner kept for this visit and
               --  attempt, if it kept one, put in Wait with the home it is
               --  kept under and the day it started.
               procedure Add_Session
                 (Wait : in out Waits.Wait; Visit, Attempt : Positive) is
               begin
                  if Runner in Process_Runners.Process_Runner'Class then
                     declare
                        Kept : Process_Runners.Process_Runner'Class renames
                          Process_Runners.Process_Runner'Class (Runner);
                     begin
                        Wait.Home := Kept.Home;
                        if Kept.Has_Last
                          and then To_String (Kept.Last_Step) = Step
                          and then Kept.Last_Visit = Visit
                          and then Kept.Last_Attempt = Attempt
                          and then Length (Kept.Last_Session) > 0
                        then
                           Wait.Session :=
                             Synapse.Core.Optional_Text.Of_Value
                               (Kept.Last_Session);
                           Wait.Day := Kept.Last_Day;
                        end if;
                     end;
                  end if;
               end Add_Session;

               --  Puts the edge with Ask to a person through the run's
               --  escalation and does what they decide: take the edge, give
               --  the step instructions, or give its result in the session
               --  they attached to. A wait nobody answers within the wait
               --  limit fails the run as `unanswered`.
               procedure Wait_For_Person is
                  Item    : Resolved.Step;
                  Found   : Boolean;
                  Visit   : constant Positive := Before.Steps_Run + 1;
                  Attempt : constant Positive :=
                    Positive'Max (1, Recording.Last_Attempt);
                  Wait    : Waits.Wait;
               begin
                  Find_Step (Pipeline, Step, Item, Found);
                  Wait :=
                    (Kind        => Waits.Edge,
                     Step        => To_Unbounded_String (Step),
                     Visit       => Visit,
                     Attempt     => Attempt,
                     Question    =>
                       To_Unbounded_String
                         (Without_Prompt (Questions.Text (Run))),
                     Harness     => Item.Harness,
                     Permissions => Level_Of (Item),
                     Model       => Item.Model,
                     Effort      => Item.Effort,
                     Session     => Synapse.Core.Optional_Text.None,
                     Directory   => Settings.Working_Directory,
                     Home        => Null_Unbounded_String,
                     Day         =>
                       To_Unbounded_String (Session_Support.Today),
                     Since       => Null_Unbounded_String);
                  Add_Session (Wait, Visit, Attempt);
                  Recorder.Publish (Run);
                  Record_Asked;
                  loop
                     declare
                        Reply : constant Escalations.Reply :=
                          Escalation.Ask (Wait);
                     begin
                        case Reply.Kind is
                           when Escalations.Took =>
                              Record_Answered
                                ([Member
                                    ("answer", JSON.Make_String ("take"))],
                                 Reply.By);
                              Run := Engine.Answer_Question
                                (Pipeline, Run, True, Before);
                              return;

                           when Escalations.Answered =>
                              Continue_With (To_String (Reply.Text), Reply.By);
                              return;

                           when Escalations.Final =>
                              declare
                                 Checked : constant
                                   Session_Support.Checked_Result :=
                                     Session_Support.Result_Of
                                       (Sessions.Request_For
                                          (Item, Before, Settings, Attempt,
                                           Pipeline.Input),
                                        To_String (Reply.Said));
                              begin
                                 if Checked.Valid then
                                    Record_Answered
                                      ([Member
                                          ("answer",
                                           JSON.Make_String ("attached"))]);
                                    Run := Engine.Advance
                                      (Pipeline,
                                       Engine.Instruct (Pipeline, Run),
                                       Envelopes.To_JSON (Checked.Result));
                                    if Run.Status /= States.Failed then
                                       Keep_Output.all;
                                    end if;
                                    Escalation.Result_Taken;
                                    return;
                                 end if;
                                 Escalation.Not_A_Result
                                   (To_String (Checked.Reason));
                              end;

                           when Escalations.Unanswered =>
                              Run := Before;
                              Run.Status := States.Failed;
                              Run.Failure :=
                                (Kind    => Failures.Unanswered,
                                 Step    => To_Unbounded_String (Step),
                                 Message =>
                                   To_Unbounded_String
                                     ("nobody answered whether step " & Step
                                      & " takes its edge with Ask within "
                                      & "the wait limit"),
                                 Reset   => <>);
                              return;
                        end case;
                     end;
                  end loop;
               end Wait_For_Person;

               --  Puts the question to the person, with the run said to be
               --  waiting for them, and gives what Read gets back.
               generic
                  type Answer is private;
                  with function Read
                    (Env : Environment; Question : String) return Answer;
               function Put_To_Person return Answer;

               function Put_To_Person return Answer is
                  Question : constant String := Questions.Text (Run);
               begin
                  Recorder.Publish (Run);
                  Recorder.Attend
                    (Step, Inspection.Waiting, Question,
                     In_Session => False);
                  Record_Asked;
                  return Result : constant Answer := Read (Env, Question) do
                     Recorder.Attend
                       (Step, Inspection.Running, In_Session => False);
                  end return;
               end Put_To_Person;
            begin
               if Run.Asked.Ask then
                  if Attended = null and then Deferred /= null then
                     Wait_For_Person;
                  elsif Attended = null then
                     Run := Engine.Answer_Question
                       (Pipeline, Run, True, Before);
                  else
                     declare
                        function Instructions_Of is new Put_To_Person
                          (Synapse.Core.Optional_Text.Option,
                           Questions.Read_Instructions);

                        Given : constant Synapse.Core.Optional_Text.Option :=
                          Instructions_Of;
                     begin
                        if not Given.Found then
                           Record_Answered
                             ([Member ("answer", JSON.Make_String ("take"))]);
                           Run := Engine.Answer_Question
                             (Pipeline, Run, True, Before);
                        else
                           Continue_With (To_String (Given.Value));
                        end if;
                     end;
                  end if;
               else
                  declare
                     function Yes_Of is new Put_To_Person
                       (Boolean, Questions.Ask);

                     Yes : constant Boolean :=
                       (if Attended = null then False else Yes_Of);
                  begin
                     if Attended = null then
                        Record_Asked;
                     end if;
                     Record_Answered
                       ([Member
                           ("answer",
                            JSON.Make_String (if Yes then "yes" else "no"))]);
                     Run := Engine.Answer_Question
                       (Pipeline, Run, Yes, Before);
                  end;
               end if;
            end;
         end loop;
      end Answer_Questions;

      --  What the run's record asks for, when it has one.
      function Pause_Asked return Waits.Pause_Options.Option is
        (if Claimed.Registered
         then Waits.Pause_Asked (Env.Registry.all, Id)
         else Waits.Pause_Options.None);

      procedure Remove_Pause is
      begin
         if Claimed.Registered then
            declare
               Removed : constant Boolean := Env.Registry.Remove_Pause (Id);
               pragma Unreferenced (Removed);
            begin
               null;
            end;
         end if;
      end Remove_Pause;

      --  Holds the run before Step, the step that comes next, for as long as
      --  its record asks for a pause. A request that was taken back before
      --  the run came here is removed, and leaves nothing in the record.
      procedure Hold_While_Paused (Step : String) is
         Request : Waits.Pause_Options.Option := Pause_Asked;
      begin
         if not Request.Found then
            return;
         end if;
         if not Request.Value.Paused then
            Remove_Pause;
            return;
         end if;
         Recorder.Pause (Step, Request.Value.By);
         loop
            Request := Pause_Asked;
            exit when not Request.Found or else not Request.Value.Paused;
            delay Pause_Poll;
         end loop;
         Remove_Pause;
         Recorder.Resume
           (Step,
            (if Request.Found then Request.Value.By
             else Synapse.Core.Optional_Text.None));
      end Hold_While_Paused;

      --  The run itself: every step, with what happens recorded for whoever
      --  asks and a line for whoever is watching.
      procedure Go (Listening : Boolean; Reason : String) is
      begin
         if not Listening and then Reason /= "" then
            Complain
              (Env,
               "warning: introspection is unavailable: " & Reason & LF);
         end if;
         if Attended = null then
            Printer.Run_Started (Id);
         end if;
         Recorder.Record_Event
           ("run.started", To_String (Run.Current_Step),
            JSON.Make_Object
              ([Member
                  ("pipeline",
                   JSON.Make_String (To_String (Pipeline.Name)))]));
         while not States.Is_Terminal (Run) loop
            declare
               Before : constant States.State := Run;
               Step   : constant String := To_String (Run.Current_Step);
               --  The visit's number, as Sessions.Request_For gives it to
               --  the step's sessions.
               Visit  : constant Positive := Run.Steps_Run + 1;

               --  The result the run routes on, kept for whoever looks at
               --  the visit.
               procedure Keep_Output is
               begin
                  Recorder.Record_Output
                    (Image (Visit) & "-" & Step & "-"
                     & Image (Recording.Last_Attempt) & ".json",
                     JSON.To_String (Run.Previous_Output));
               end Keep_Output;
            begin
               Hold_While_Paused (Step);
               Recorder.Record_Event ("step.started", Step, JSON.Null_Value);
               if Attended = null then
                  declare
                     Item  : Resolved.Step;
                     Found : Boolean;
                  begin
                     Find_Step (Pipeline, Step, Item, Found);
                     if Found then
                        Printer.Step_Started (Step, Item.Harness, Item.Model);
                     end if;
                  end;
               end if;
               Run := Engine.Execute_Step
                 (Pipeline, Run, Settings, Recording, Child_Runner'Access);
               --  A person who is asked can read the result while the run
               --  waits.
               if Run.Status = States.Asking
                 and then (Attended /= null
                           or else (Deferred /= null and then Run.Asked.Ask))
               then
                  Keep_Output;
               end if;
               Answer_Questions (Step, Before, Keep_Output'Access);
               if Attended = null then
                  Printer.Step_Ended;
               end if;
               --  Kept before the record says the run ended, so whoever reads
               --  that finds it.
               if States.Is_Terminal (Run) then
                  Recording.Finish (To_String (Settings.Working_Directory));
               end if;
               Recorder.Publish (Run);
               if Run.Status = States.Failed then
                  Recorder.Record_Event
                    ("run.failed", Step,
                     JSON.Make_Object
                       ([Member
                           ("kind",
                            JSON.Make_String
                              (Failures.Name_Of (Run.Failure.Kind))),
                         Member
                           ("message",
                            JSON.Make_String
                              (To_String (Run.Failure.Message)))]));
               elsif Run.Caught.Present
                 and then To_String (Run.Caught.Failure.Step) = Step
               then
                  --  The step failed and its handler caught it: the visit
                  --  stays failed in the record, and the run goes on at the
                  --  handler with no result of its own kept.
                  declare
                     Kind    : constant String :=
                       Failures.Name_Of (Run.Caught.Failure.Kind);
                     Message : constant String :=
                       To_String (Run.Caught.Failure.Message);
                     Handler : constant String :=
                       To_String (Run.Current_Step);
                  begin
                     Recorder.Record_Event
                       ("failure.caught", Step,
                        JSON.Make_Object
                          ([Member ("kind", JSON.Make_String (Kind)),
                            Member ("message", JSON.Make_String (Message)),
                            Member ("handler", JSON.Make_String (Handler)),
                            Member
                              ("visit",
                               JSON.Make_Integer
                                 (Long_Long_Integer (Run.Caught.Visit))),
                            Member
                              ("child",
                               (if Length (Run.Caught.Child) = 0
                                then JSON.Null_Value
                                else JSON.Make_String
                                  (To_String (Run.Caught.Child))))]));
                     Tell
                       ("step " & Step & " failed: " & Kind & ": " & Message
                        & " -> " & Handler & LF);
                  end;
               else
                  Recorder.Record_Event
                    ("step.finished", Step,
                     JSON.Make_Object
                       ([Member
                           ("outcome", JSON.Make_String (Outcome_Of (Run))),
                         Member
                           ("next",
                            JSON.Make_String
                              (To_String (Run.Current_Step)))]));
                  Keep_Output;
                  Tell
                    ("step " & Step & ": " & Outcome_Of (Run) & " -> "
                     & (if Run.Status = States.Completed then "done"
                        else To_String (Run.Current_Step)) & LF);
                  if Run.Status = States.Completed then
                     Recorder.Record_Event
                       ("run.completed", Step, JSON.Null_Value);
                  end if;
               end if;
            end;
         end loop;
         --  A pause asked for during the last step has nothing to hold.
         Remove_Pause;
      end Go;
   begin
      Recording.Id := To_Unbounded_String (Id);
      Recording.Largest := Settings.Changes_File_Limit;
      Recording.Warnings := Warnings'Unchecked_Access;
      Child_Runner.Id := To_Unbounded_String (Id);
      Child_Runner.Depth := Depth;
      Child_Runner.Answering := Answering;
      Child_Runner.Selection := Selection;
      Child_Runner.Records_Root := Settings.Records_Root;
      Recorder.Start
        (Id, Claimed.Registered, Descriptions.Describe (Pipeline, Settings),
         Run, To_String (Settings.Working_Directory), Answering,
         Selection, Parent, Process_Ids.Current);
      if Deferred /= null then
         Escalation.Id := To_Unbounded_String (Id);
         Escalation.Wait_Limit := Wait_Limit;
         Escalation.Told := Printer'Unchecked_Access;
         Escalation.Alive := Process_Ids.Is_Alive'Access;
         Deferred.Target := Escalation'Unchecked_Access;
      end if;
      for Item of Copies loop
         Recorder.Record_Definition
           (To_String (Item.Path), To_String (Item.Content));
      end loop;
      if Attended /= null then
         Attended.Observer := Observer'Unchecked_Access;
         Recorder.Attend (To_String (Run.Current_Step), Inspection.Running);
      end if;
      if Length (Settings.Records_Root) > 0 then
         Inspectors.Serve_While
           (Env.Inspector.all,
            Env.Inspector.Endpoint_For
              (To_String (Settings.Records_Root), Id),
            Context, Go'Access);
      else
         Go (False, "");
      end if;
      if Deferred /= null then
         Deferred.Target := null;
      end if;
      if Run.Status = States.Failed then
         Complain (Env, "error: " & Cause_Of (Run) & LF);
         return 1;
      end if;
      Say (Env, JSON.To_String (Run.Previous_Output) & LF);
      return 0;
   end Run_Claimed;

   --  Takes the id of the run, keeps the name it was given, if any, and runs
   --  it, or says why it cannot. A name that cannot be kept is only a
   --  warning: the run goes on without one.
   function Run_To_The_End
     (Env      : Environment;
      Pipeline : Resolved.Pipeline;
      Settings : Configs.Config;
      Input    : JSON.Value;
      Copies   : Definition_Copies.Copy_Vectors.Vector;
      Wanted   : String;
      Run_Name : String;
      Runner   : in out Session_Runner.Runner'Class;
      Selection : Selections.Selection;
      Parent   : Inspection.Parent_Link;
      Depth    : Positive;
      Attended : access Interactive_Runners.Interactive_Runner := null;
      Deferred : access Deferred_Escalation := null;
      Wait_Limit : Duration := Record_Escalations.Forever)
      return Exit_Code
   is
      Taken : constant Claiming := Claim_Id (Env, Settings, Wanted);
   begin
      if Length (Taken.Refusal) > 0 then
         Complain (Env, "error: " & To_String (Taken.Refusal) & LF);
         return 1;
      end if;
      if Run_Name /= ""
        and then not
          (Taken.Claimed.Registered
           and then Env.Registry.Replace_Name
                      (To_String (Taken.Claimed.Id), Run_Name))
      then
         Complain
           (Env,
            "warning: cannot record the name of "
            & To_String (Taken.Claimed.Id) & LF);
      end if;
      return Run_Claimed
        (Env, Pipeline, Settings, Input, Copies, Taken.Claimed, Runner,
         Selection, Parent, Depth, Attended, Deferred, Wait_Limit);
   end Run_To_The_End;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Name       : Unbounded_String;
      Input_Path : Unbounded_String;
      Has_Input  : Boolean := False;
      Wanted_Id  : Unbounded_String;
      Has_Id     : Boolean := False;
      Run_Name   : Unbounded_String;
      Has_Name   : Boolean := False;
      Interactive : Boolean := False;
      Unattended : Boolean := False;
      Limit_Text : Unbounded_String;
      Has_Limit  : Boolean := False;
      Wait_Limit : Duration := Record_Escalations.Forever;
      Has_Data   : Boolean := False;
      Parent_Text : Unbounded_String;
      Has_Parent : Boolean := False;
      Depth_Text : Unbounded_String;
      Has_Depth  : Boolean := False;
      Parent     : Inspection.Parent_Link;
      Depth      : Positive := 1;
      Flags      : Loading.Selection_Flags;
      Picked     : Selections.Selection;
      Chosen     : Boolean;
      I          : Positive := Args.First_Index;
   begin
      while I <= Args.Last_Index loop
         declare
            Arg    : constant String := To_String (Args (I));
            Status : constant Loading.Flag_Status :=
              Loading.Take_Flag (Args, I, Flags);
         begin
            if Status = Loading.Refused then
               return Usage_Error (Env, Usage);
            elsif Status = Loading.Taken then
               null;
            elsif Arg = "--input" or else Arg = "--data" then
               if Has_Input or else Has_Data or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Input := Arg = "--input";
               Has_Data := Arg = "--data";
               I := I + 1;
               Input_Path := Args (I);
            elsif Arg = "--parent" then
               if Has_Parent or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Parent := True;
               I := I + 1;
               Parent_Text := Args (I);
            elsif Arg = "--depth" then
               if Has_Depth or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Depth := True;
               I := I + 1;
               Depth_Text := Args (I);
            elsif Arg = "--interactive" then
               if Interactive then
                  return Usage_Error (Env, Usage);
               end if;
               Interactive := True;
            elsif Arg = "--unattended" then
               if Unattended then
                  return Usage_Error (Env, Usage);
               end if;
               Unattended := True;
            elsif Arg = "--wait-limit" then
               if Has_Limit or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Limit := True;
               I := I + 1;
               Limit_Text := Args (I);
            elsif Arg = "--id" then
               if Has_Id or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Id := True;
               I := I + 1;
               Wanted_Id := Args (I);
            elsif Arg = "--name" then
               if Has_Name or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Name := True;
               I := I + 1;
               Run_Name := Args (I);
            elsif Arg'Length >= 2 and then Arg (Arg'First .. Arg'First + 1) =
                  "--"
            then
               return Usage_Error (Env, Usage);
            elsif Length (Name) > 0 then
               return Usage_Error (Env, Usage);
            else
               Name := To_Unbounded_String (Arg);
            end if;
         end;
         I := I + 1;
      end loop;
      if Length (Name) = 0
        or else (Interactive and then Unattended)
        or else (Has_Limit and then (Interactive or else Unattended))
      then
         return Usage_Error (Env, Usage);
      end if;
      if Has_Limit then
         declare
            Ok : Boolean;
         begin
            Clients.Read_Limit
              (Env, "--wait-limit", To_String (Limit_Text), Wait_Limit, Ok);
            if not Ok then
               return Usage_Error (Env, Usage);
            end if;
         end;
      end if;
      Picked := Loading.Selection_Of (Env, Flags, Chosen);
      if not Chosen then
         return Usage_Error (Env, Usage);
      end if;
      if Has_Id and then not Id_Claims.Is_Valid (To_String (Wanted_Id)) then
         Complain
           (Env,
            "error: --id must be 1 to 64 letters, digits, '_' or '-'" & LF);
         return Usage_Error (Env, Usage);
      end if;
      if Has_Parent then
         declare
            Ok : Boolean;
         begin
            Parse_Parent (To_String (Parent_Text), Parent, Ok);
            if not Ok then
               Complain
                 (Env,
                  "error: --parent must be <execution-id>/<step>/<visit>, "
                  & "the visit a whole number from 1" & LF);
               return Usage_Error (Env, Usage);
            end if;
         end;
      end if;
      if Has_Depth then
         declare
            Level : constant Natural := Whole_Number (To_String (Depth_Text));
         begin
            if Level = 0 then
               Complain
                 (Env, "error: --depth must be a whole number from 1" & LF);
               return Usage_Error (Env, Usage);
            end if;
            if Level > Children.Deepest then
               Complain
                 (Env,
                  "error: a run can be nested at most "
                  & Image (Children.Deepest) & " levels deep" & LF);
               return 1;
            end if;
            Depth := Level;
         end;
      end if;
      if Has_Name
        and then not Registry_Store.Is_Run_Name (To_String (Run_Name))
      then
         Complain
           (Env,
            "error: --name must be one line of 1 to "
            & Image (Registry_Store.Longest_Run_Name)
            & " characters, not only spaces" & LF);
         return Usage_Error (Env, Usage);
      end if;

      declare
         Wanted   : constant String := To_String (Name);
         Settled  : constant Configs.Config_Results.Result :=
           Configs.Resolve (Env.Vars.all, Env.Files.Current_Directory);
      begin
         if not Configs.Config_Results.Is_Success (Settled) then
            Complain
              (Env,
               "error: " & To_String (Configs.Config_Results.Error (Settled))
               & LF);
            return 1;
         end if;
         declare
            Settings : constant Configs.Config :=
              Configs.Config_Results.Value (Settled);
            Input    : JSON.Value := JSON.Null_Value;
         begin
            if Has_Input or else Has_Data then
               declare
                  Read : Boolean;
               begin
                  Loading.Read_Input
                    (Env, To_String (Input_Path), Input, Read);
                  if not Read then
                     return 1;
                  end if;
               end;
               --  Data is a result's data, a JSON object; anything else
               --  would quietly give no input at all.
               if Has_Data and then JSON.Kind_Of (Input) /= JSON.JSON_Object
               then
                  Complain
                    (Env,
                     "error: --data " & To_String (Input_Path)
                     & " is not a JSON object" & LF);
                  return 2;
               end if;
            end if;

            declare
               Loaded   : Boolean;
               Pipeline : Resolved.Pipeline;
               File     : Unbounded_String;
            begin
               Loading.Load
                 (Env, Wanted, Loaded, Pipeline, File, Selection => Picked);
               if not Loaded then
                  return 1;
               end if;
               --  Data gives the members of it the pipeline's input declares.
               if Has_Data then
                  Input := Inputs.From_Data (Pipeline.Input, Input);
               end if;
               --  A refused input starts nothing: no copy, no record, no
               --  session.
               declare
                  Taken : constant Inputs.Acceptance :=
                    Inputs.Accept_Input (Pipeline.Input, Input);
               begin
                  if not Taken.Accepted then
                     for Problem of Taken.Problems loop
                        Complain (Env, "error: " & To_String (Problem) & LF);
                     end loop;
                     return 2;
                  end if;
                  Input := Taken.Input;
               end;
               declare
                  Copies : constant Definition_Copies.Copy_Vectors.Vector :=
                    Definition_Copies.Collect
                      (Env.Files.all, Pipeline, To_String (File));

                  --  A run asks by question unless it runs in a terminal or
                  --  is unattended, and when it has a record to wait in.
                  Asks     : constant Boolean :=
                    not Interactive and then not Unattended
                    and then Length (Settings.Records_Root) > 0;
                  Deferred : aliased Deferred_Escalation;
                  Waiting  : access Deferred_Escalation;
                  To_Person : access Escalations.Escalation'Class;
               begin
                  if Asks then
                     Waiting := Deferred'Unchecked_Access;
                     To_Person := Deferred'Unchecked_Access;
                  end if;
                  if Interactive then
                     if Settings.Runner /= Configs.Process_Runner then
                        Complain
                          (Env,
                           "error: --interactive needs the process runner, "
                           & "not a scripted one" & LF);
                        return 1;
                     end if;
                     declare
                        Problems : constant Lists.Vector :=
                          Interactive_Harnesses.Problems (Pipeline);
                     begin
                        for Problem of Problems loop
                           Complain
                             (Env, "error: " & To_String (Problem) & LF);
                        end loop;
                        if not Problems.Is_Empty then
                           return 1;
                        end if;
                     end;
                     declare
                        Runner : aliased Interactive_Runners.Interactive_Runner
                          (Env.Sessions, Env.Terminal, Env.Files,
                           Env.Registry);
                     begin
                        Runner.Home :=
                          Interactive_Runners.Home_Of (Env.Vars.all);
                        return Run_To_The_End
                          (Env, Pipeline, Settings, Input, Copies,
                           To_String (Wanted_Id), To_String (Run_Name),
                           Runner, Picked, Parent, Depth,
                           Runner'Unchecked_Access);
                     end;
                  end if;
                  if Settings.Runner = Configs.Process_Runner then
                     declare
                        Runner : Process_Runners.Process_Runner
                          (Env.Sessions, Env.Files, Env.Registry);
                     begin
                        Runner.Escalation := To_Person;
                        Runner.Home :=
                          Interactive_Runners.Home_Of (Env.Vars.all);
                        return Run_To_The_End
                          (Env, Pipeline, Settings, Input, Copies,
                             To_String (Wanted_Id), To_String (Run_Name),
                             Runner, Picked, Parent, Depth,
                             Deferred => Waiting, Wait_Limit => Wait_Limit);
                     end;
                  end if;
                  declare
                     Script :
                       constant Scripted_Runners.Script_Results.Result :=
                       Scripted_Runners.Load
                         (Env.Files.all, To_String (Settings.Script));
                  begin
                     if not Scripted_Runners.Script_Results.Is_Success (Script)
                     then
                        Complain
                          (Env,
                           "error: "
                           & To_String
                               (Scripted_Runners.Script_Results.Error (Script))
                           & LF);
                        return 1;
                     end if;
                     declare
                        Runner : Scripted_Runners.Scripted_Runner :=
                          Scripted_Runners.Create
                            (Scripted_Runners.Script_Results.Value (Script),
                             To_Person);
                     begin
                        return Run_To_The_End
                          (Env, Pipeline, Settings, Input, Copies,
                             To_String (Wanted_Id), To_String (Run_Name),
                             Runner, Picked, Parent, Depth,
                             Deferred => Waiting, Wait_Limit => Wait_Limit);
                     end;
                  end;
               end;
            end;
         end;
      end;
   end Run;

end Synapse.Pipeline.Commands.Run;
