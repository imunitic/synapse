with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Note_Text;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Continuations;
with Synapse.Pipeline.Definition_Copies;
with Synapse.Pipeline.Descriptions;
with Synapse.Pipeline.Engine;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Id_Claims;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Inspectors;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Interactive_Runners;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Process_Runners;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Quota_Runners;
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
with Synapse.Pipeline.Commands.Zone_Offsets;

package body Synapse.Pipeline.Commands.Run is

   use Ada.Strings.Unbounded;
   use type Loading.Flag_Status;
   use type Configs.Runner_Kind;
   use type States.Run_Status;
   use type Synapse.Core.JSON.Kind;
   use type Synapse.Core.JSON.Value;
   use type Escalations.Reply_Kind;
   use type Harnesses.Harness_Kind;
   use type Registry_Store.Holder;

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

   --  Whether the step called Name runs on Harness.
   function Runs_On
     (Pipeline : Resolved.Pipeline;
      Name     : String;
      Harness  : Harnesses.Harness_Kind) return Boolean
   is (for some Item of Pipeline.Steps =>
         To_String (Item.Name) = Name and then Item.Harness = Harness);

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
   procedure Put (E : in out Deferred_Escalation; Wait : Waits.Wait);

   overriding
   function Reply_So_Far
     (E : in out Deferred_Escalation) return Escalations.Reply;

   overriding
   procedure Withdraw (E : in out Deferred_Escalation);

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
   procedure Put (E : in out Deferred_Escalation; Wait : Waits.Wait) is
   begin
      if E.Target /= null then
         E.Target.Put (Wait);
      end if;
   end Put;

   overriding
   function Reply_So_Far
     (E : in out Deferred_Escalation) return Escalations.Reply is
   begin
      if E.Target = null then
         return (Kind => Escalations.Unanswered, others => <>);
      end if;
      return E.Target.Reply_So_Far;
   end Reply_So_Far;

   overriding
   procedure Withdraw (E : in out Deferred_Escalation) is
   begin
      if E.Target /= null then
         E.Target.Withdraw;
      end if;
   end Withdraw;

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

   --  Holds the record of the new run Id, so that others can tell that its
   --  program is there. A lock that cannot be made is no reason to stop it:
   --  its process id is in the record as well.
   procedure Hold_Record (Env : Environment; Id : String) is
      Ignored : constant Registry_Store.Hold_Result := Env.Registry.Hold (Id);
      pragma Unreferenced (Ignored);
   begin
      null;
   end Hold_Record;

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
         return Taken : constant Claiming :=
           (Claimed =>
              Id_Claims.Take (Env.Registry.all, Inspectors.New_Id'Access),
            Refusal => Null_Unbounded_String)
         do
            if Taken.Claimed.Registered then
               Hold_Record (Env, To_String (Taken.Claimed.Id));
            end if;
         end return;
      end if;
      case Id_Claims.Take_Named (Env.Registry.all, Wanted) is
         when Id_Claims.Named_Claimed =>
            Hold_Record (Env, Wanted);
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

   --  What a run begins with: a new one with its input, the id that was
   --  asked for and the name it was given, each empty when there is none, or
   --  one that goes on with its record, and why it had failed, if it had.
   type Beginning (Continues : Boolean := False) is record
      case Continues is
         when False =>
            Input    : JSON.Value;
            Wanted   : Unbounded_String;
            Run_Name : Unbounded_String;
         when True =>
            From     : Continuations.Continuation;
            Failure  : Synapse.Core.Optional_Text.Option;
      end case;
   end record;

   --  Removes from the record of Id a request to pause its last program and,
   --  unless the run Waits_Again for the same, what that program waited for
   --  and the reply to it.
   procedure Forget_Requests
     (Env : Environment; Id : String; Waits_Again : Boolean)
   is
      Pause : constant Boolean := Env.Registry.Remove_Pause (Id);
      pragma Unreferenced (Pause);
   begin
      if not Waits_Again then
         declare
            Waiting : constant Boolean := Env.Registry.Remove_Waiting (Id);
            Reply   : constant Boolean := Env.Registry.Remove_Reply (Id);
            pragma Unreferenced (Waiting, Reply);
         begin
            null;
         end;
      end if;
   end Forget_Requests;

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

   --  Runs the pipeline with Runner, from its first step or from where Start
   --  goes on, and says how it ended. While it goes on, the run can be asked
   --  about from outside, where the transport can listen; whether it can
   --  never changes the run.
   function Run_Claimed
     (Env      : Environment;
      Pipeline : Resolved.Pipeline;
      Settings : Configs.Config;
      Start    : Beginning;
      Copies   : Definition_Copies.Copy_Vectors.Vector;
      Claimed  : Id_Claims.Claim;
      Runner   : in out Session_Runner.Runner'Class;
      Selection : Selections.Selection;
      Parent   : Inspection.Parent_Link;
      Depth    : Positive;
      Attended : access Interactive_Runners.Interactive_Runner := null;
      Deferred : access Deferred_Escalation := null;
      Wait_Limit : Duration := Record_Escalations.Forever;
      Wait_For_Quota : Boolean := False)
      return Exit_Code
   is
      Run     : States.State :=
        (if Start.Continues then Start.From.Run
         else States.Initial (Pipeline, Start.Input));
      --  Whether a continued run begins with the question whether an edge may
      --  be taken, which the step that has finished left.
      Asks_Edge : constant Boolean := Run.Status = States.Asking;
      --  Whether it begins with waiting for what its last program waited for:
      --  a person, for that edge or for the answer to an agent's question.
      Waits_Again : constant Boolean :=
        Start.Continues and then Deferred /= null
        and then (if Asks_Edge then Run.Asked.Ask
                  else Start.From.Pending.Found);
      --  The number of the next step's first attempt. For the visit a
      --  continued run was in it is the one after those it has had, or the
      --  last of them when that waits for an answer.
      First_Attempt : Positive :=
        (if not Start.Continues or else Asks_Edge then 1
         elsif Waits_Again then Positive'Max (1, Start.From.Attempts)
         else Start.From.Attempts + 1);
      --  The child run that the session whose question is asked again was
      --  told of, for a step that runs a pipeline.
      Reported : Sessions.Child_Report := (Present => False);
      Context : aliased Contexts.Execution_Context;
      Id      : constant String := To_String (Claimed.Id);
      Recorder : aliased Recorders.Recorder
        (Context'Access, Env.Registry, Env.Clock);
      Zones     : aliased Zone_Offsets.System_Zones
        (Env.Files, Env.Sessions);
      --  Waits for a used-up quota, when the run is one that does.
      Quota     : aliased Quota_Runners.Quota_Runner
        (Runner'Access, Recorder'Access, Zones'Access);
      Recording : Recording_Runners.Recording_Runner
        (Quota'Access, Recorder'Access, Env.Trees);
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
         Trees     => Env.Trees, Times => Env.Times, Argv0 => Env.Argv0);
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

      --  A wait of Kind for a person, who is asked Question about the step
      --  called Step, with no session.
      function Wait_For
        (Kind           : Waits.Wait_Kind;
         Step           : String;
         Visit, Attempt : Positive;
         Question       : String) return Waits.Wait
      is
         Item  : Resolved.Step;
         Found : Boolean;
      begin
         Find_Step (Pipeline, Step, Item, Found);
         return
           (Kind        => Kind,
            Step        => To_Unbounded_String (Step),
            Visit       => Visit,
            Attempt     => Attempt,
            Question    => To_Unbounded_String (Question),
            Harness     => Item.Harness,
            Permissions => Level_Of (Item),
            Model       => Item.Model,
            Effort      => Item.Effort,
            Session     => Synapse.Core.Optional_Text.None,
            Directory   => Settings.Working_Directory,
            Home        => Null_Unbounded_String,
            Day         => To_Unbounded_String (Session_Support.Today),
            Since       => Null_Unbounded_String);
      end Wait_For;

      --  Asks whether the run may take more steps when Next, the run as it
      --  would go on with a session of its step, has taken as many as it may.
      --  A yes allows them in Next, and Allowed is True. Otherwise Next is
      --  unchanged: it is below its limit, or nobody can answer, or the
      --  answer was no, or none came within the wait limit, and the engine
      --  then fails the run when it is to start the session.
      procedure Ask_For_Steps
        (Next    : in out States.State;
         Visit   : Positive;
         Attempt : Positive;
         Allowed : out Boolean)
      is
         Held : constant States.State :=
           Engine.Hold_To_Ceiling (Pipeline, Next, Settings);
         Step : constant String := To_String (Next.Current_Step);

         --  Why the run would fail, as the question.
         function Question return String is
            Reason : constant String := To_String (Held.Failure.Message);
         begin
            return
              Ada.Characters.Handling.To_Upper (Reason (Reason'First))
              & Reason (Reason'First + 1 .. Reason'Last) & ". May it take "
              & Image (Configs.Ceiling_Of (Settings, Pipeline)) & " more?";
         end Question;
      begin
         Allowed := False;
         if Held.Status /= States.Failed then
            return;
         elsif Attended /= null then
            Recorder.Attend (Step, Inspection.Waiting, Question);
            Allowed := Questions.Ask (Env, Question & " [y/N] ");
            Recorder.Attend (Step, Inspection.Running);
         elsif Deferred /= null then
            declare
               Reply : constant Escalations.Reply :=
                 Escalation.Ask
                   (Wait_For (Waits.Steps, Step, Visit, Attempt, Question));
            begin
               Allowed := Reply.Kind = Escalations.Took;
            end;
         end if;
         if Allowed then
            Next := Engine.Allow_More_Steps (Next);
         end if;
      end Ask_For_Steps;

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
      --  result there instead. Unanswered is the question the run failed on
      --  because nobody answered it, if it did. Before gets the steps a
      --  person allows beyond the run's limit.
      procedure Answer_Questions
        (Step        : String;
         Before      : in out States.State;
         Unanswered  : out Recorders.Open_Question;
         Keep_Output : not null access procedure)
      is
         use type JSON.Member_Array;
      begin
         Unanswered := (Present => False);
         while Run.Status = States.Asking loop
            declare
               Asked : constant JSON.Member_Array :=
                 States.Question_Members (Run.Asked);

               --  What the record keeps to ask the same again.
               Question_Asked : constant Recorders.Open_Question :=
                 (Present => True, State => Run, Before => Before);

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
               --  them. Until that has ended, the record says that the run is
               --  in the step and asks nothing, so a run that is stopped
               --  meanwhile tries the step again and does not ask about the
               --  edge with the result the person sent back.
               procedure Continue_With
                 (Text : String;
                  By   : Synapse.Core.Optional_Text.Option :=
                    Synapse.Core.Optional_Text.None)
               is
                  In_Step : States.State := Before;
                  Allowed : Boolean;
               begin
                  Record_Answered
                    ([Member ("answer", JSON.Make_String ("instructions")),
                      Member ("instructions", JSON.Make_String (Text))],
                     By);
                  In_Step.Instructed := Run.Instructed + 1;
                  Recorder.Publish (In_Step);
                  Ask_For_Steps
                    (In_Step, Before.Steps_Run + 1, Recording.Last_Attempt,
                     Allowed);
                  if Allowed then
                     Recorder.Publish (In_Step);
                     Run.Extra_Steps := In_Step.Extra_Steps;
                     Before.Extra_Steps := In_Step.Extra_Steps;
                  end if;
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
                  Wait := Wait_For
                    (Waits.Edge, Step, Visit, Attempt,
                     Without_Prompt (Questions.Text (Run)));
                  Add_Session (Wait, Visit, Attempt);
                  Recorder.Publish (Run, Question_Asked);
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
                              Unanswered := Question_Asked;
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

                           when Escalations.Not_Yet =>
                              null;  --  Ask never says so.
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
                  Recorder.Publish (Run, Question_Asked);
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
         --  The step has finished, and only its edge is to be asked about.
         Finished : Boolean := Asks_Edge;
      begin
         if not Listening and then Reason /= "" then
            Complain
              (Env,
               "warning: introspection is unavailable: " & Reason & LF);
         end if;
         if Attended = null then
            Printer.Run_Started (Id);
         end if;
         --  The record of a continued run says so already.
         if not Start.Continues then
            Recorder.Record_Event
              ("run.started", To_String (Run.Current_Step),
               JSON.Make_Object
                 ([Member
                     ("pipeline",
                      JSON.Make_String (To_String (Pipeline.Name)))]));
         end if;
         while not States.Is_Terminal (Run) loop
            declare
               Before : States.State :=
                 (if Finished then Start.From.Before else Run);
               Step   : constant String := To_String (Run.Current_Step);
               --  The visit's number, as Sessions.Request_For gives it to
               --  the step's sessions.
               Visit  : constant Positive := Before.Steps_Run + 1;
               --  The question nobody answered, if the run fails on one.
               Unanswered : Recorders.Open_Question;

               --  The result the run routes on, kept for whoever looks at
               --  the visit.
               procedure Keep_Output is
               begin
                  Recorder.Record_Output
                    (Image (Visit) & "-" & Step & "-"
                     & Image (Recording.Last_Attempt) & ".json",
                     JSON.To_String (Run.Previous_Output));
               end Keep_Output;

               --  Runs the step, unless the run is to pause before it.
               procedure Run_Step is
                  Allowed : Boolean;
               begin
                  Ask_For_Steps (Run, Visit, First_Attempt, Allowed);
                  if Allowed then
                     Before := Run;
                     Recorder.Publish (Run);
                  end if;
                  Hold_While_Paused (Step);
                  Recorder.Record_Event
                    ("step.started", Step, JSON.Null_Value);
                  if Attended = null then
                     declare
                        Item  : Resolved.Step;
                        Found : Boolean;
                     begin
                        Find_Step (Pipeline, Step, Item, Found);
                        if Found then
                           Printer.Step_Started
                             (Step, Item.Harness, Item.Model);
                        end if;
                     end;
                  end if;
                  Run := Engine.Execute_Step
                    (Pipeline, Run, Settings, Recording, Child_Runner'Access,
                     First_Attempt, Reported);
                  First_Attempt := 1;
                  Reported := (Present => False);
                  --  A reply that was left is for that step's question only.
                  Escalation.Resuming := False;
                  --  A person who is asked can read the result while the run
                  --  waits.
                  if Run.Status = States.Asking
                    and then (Attended /= null
                              or else (Deferred /= null
                                       and then Run.Asked.Ask))
                  then
                     Keep_Output;
                  end if;
               end Run_Step;
            begin
               if not Finished then
                  Run_Step;
               end if;
               Finished := False;
               Answer_Questions
                 (Step, Before, Unanswered, Keep_Output'Access);
               if Attended = null then
                  Printer.Step_Ended;
               end if;
               --  Kept before the record says the run ended, so whoever reads
               --  that finds it.
               if States.Is_Terminal (Run) then
                  Recording.Finish (To_String (Settings.Working_Directory));
               end if;
               Recorder.Publish (Run, Unanswered);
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
      Quota.Waits := Wait_For_Quota;
      if Attended = null then
         Quota.Told := Printer'Unchecked_Access;
      end if;
      if Claimed.Registered then
         Quota.Id := To_Unbounded_String (Id);
      end if;
      Child_Runner.Id := To_Unbounded_String (Id);
      Child_Runner.Depth := Depth;
      Child_Runner.Answering := Answering;
      Child_Runner.Wait_For_Quota := Wait_For_Quota;
      Child_Runner.Selection := Selection;
      Child_Runner.Records_Root := Settings.Records_Root;
      Child_Runner.Directory := Settings.Working_Directory;
      if Start.Continues then
         if not Asks_Edge and then not Waits_Again then
            Child_Runner.Unfinished := Start.From.Child;
         elsif Start.From.Child.Found then
            Child_Runner.Recall (To_String (Start.From.Child.Value));
         end if;
         if Waits_Again and then not Asks_Edge
           and then Runs_Pipeline (Pipeline, To_String (Run.Current_Step))
         then
            Reported := (Present => True, Ended => Child_Runner.Last);
         end if;
         if Start.From.First_Snapshot.Found then
            Recording.Start := Start.From.First_Snapshot.Value;
         end if;
         if Asks_Edge or else Waits_Again then
            Recording.Go_On
              (Visit     =>
                 (if Asks_Edge then Start.From.Before.Steps_Run
                  else Run.Steps_Run) + 1,
               Attempt   => Positive'Max (1, Start.From.Attempts),
               Before    => Start.From.Visit_Snapshot,
               Directory => To_String (Settings.Working_Directory));
         end if;
         Forget_Requests (Env, Id, Waits_Again);
         Recorder.Continue
           (Id, Descriptions.Describe (Pipeline, Settings), Run,
            Started    => To_String (Start.From.Started),
            Last_Event => Start.From.Last_Event,
            Failure    => Start.Failure,
            Asked      =>
              (if Asks_Edge
               then (Present => True,
                     State   => Run,
                     Before  => Start.From.Before)
               else (Present => False)),
            Directory  => To_String (Settings.Working_Directory),
            Answering  => Answering,
            Selection  => Selection,
            Parent     => Parent,
            Pid        => Process_Ids.Current);
      else
         Recorder.Start
           (Id, Claimed.Registered,
            Descriptions.Describe (Pipeline, Settings),
            Run, To_String (Settings.Working_Directory), Answering,
            Selection, Parent, Process_Ids.Current);
      end if;
      if Deferred /= null then
         Escalation.Id := To_Unbounded_String (Id);
         Escalation.Wait_Limit := Wait_Limit;
         Escalation.Resuming := Waits_Again;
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
      elsif Runner in Process_Runners.Process_Runner'Class then
         Process_Runners.Process_Runner'Class (Runner).Listener :=
           Observer'Unchecked_Access;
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
         --  A child is continued by its parent.
         if Claimed.Registered and then not Inspection.Has_Parent (Parent)
         then
            Complain
              (Env,
               "continue it with: " & Clients.Continue_Command (Id) & LF);
         end if;
         return 1;
      end if;
      Say (Env, JSON.To_String (Run.Previous_Output) & LF);
      return 0;
   end Run_Claimed;

   --  The summary in the record of Id, null when it cannot be read.
   function Recorded_Summary
     (Env : Environment; Id : String) return JSON.Value
   is
      Held : constant Registry_Store.Maybe_Content :=
        Env.Registry.Read_Summary (Id);
   begin
      if not Held.Found then
         return JSON.Null_Value;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Held.Value));
      begin
         return (if Parsed.Ok then Parsed.Item else JSON.Null_Value);
      end;
   end Recorded_Summary;

   --  Says when the newest recorded run of the pipeline Name in the folder of
   --  Settings with Input can be continued. The registry is open, and the run
   --  that is about to start has no summary yet, so it is not found.
   procedure Note_Unfinished
     (Env      : Environment;
      Settings : Configs.Config;
      Name     : String;
      Input    : JSON.Value)
   is
      --  When a run started, the earliest time there is when its summary does
      --  not say.
      function Start_Of (Summary : JSON.Value) return Long_Long_Integer is
         Valid : Boolean;
         Value : Long_Long_Integer;
      begin
         Synapse.Core.Note_Text.Parse_Instant_Seconds
           (Json_Lines.Text_Member (Summary, "started"), Valid, Value);
         return (if Valid then Value else Long_Long_Integer'First);
      end Start_Of;

      Newest : JSON.Value := JSON.Null_Value;
      Id     : Unbounded_String;
   begin
      for Known of Env.Registry.Ids loop
         declare
            Summary : constant JSON.Value :=
              Recorded_Summary (Env, To_String (Known));
         begin
            if Json_Lines.Text_Member (Summary, "pipeline") = Name
              and then Json_Lines.Text_Member (Summary, "directory")
                       = To_String (Settings.Working_Directory)
              and then Json_Lines.Object_Member
                         (Json_Lines.Object_Member (Summary, "state"),
                          "initial_input") = Input
              and then (Length (Id) = 0
                        or else Start_Of (Summary) >= Start_Of (Newest))
            then
               Newest := Summary;
               Id := Known;
            end if;
         end;
      end loop;
      if Length (Id) > 0
        and then Clients.Can_Continue
                   (Env, To_String (Settings.Records_Root), To_String (Id),
                    Newest)
      then
         Complain
           (Env,
            "note: " & To_String (Id) & " is an unfinished run with the same "
            & "input; continue it with: "
            & Clients.Continue_Command (To_String (Id)) & LF);
      end if;
   end Note_Unfinished;

   --  Takes the id of a new run, keeps the name it was given, if any, and
   --  runs it, or says why it cannot. A name that cannot be kept is only a
   --  warning: the run goes on without one. A run that is continued has its
   --  id and its name, and this program holds its record.
   function Run_To_The_End
     (Env      : Environment;
      Pipeline : Resolved.Pipeline;
      Settings : Configs.Config;
      Start    : Beginning;
      Copies   : Definition_Copies.Copy_Vectors.Vector;
      Runner   : in out Session_Runner.Runner'Class;
      Selection : Selections.Selection;
      Parent   : Inspection.Parent_Link;
      Depth    : Positive;
      Attended : access Interactive_Runners.Interactive_Runner := null;
      Deferred : access Deferred_Escalation := null;
      Wait_Limit : Duration := Record_Escalations.Forever;
      Wait_For_Quota : Boolean := False)
      return Exit_Code
   is
      Taken : constant Claiming :=
        (if Start.Continues
         then (Claimed => (Id => Start.From.Id, Registered => True),
               Refusal => Null_Unbounded_String)
         else Claim_Id (Env, Settings, To_String (Start.Wanted)));
   begin
      if Length (Taken.Refusal) > 0 then
         Complain (Env, "error: " & To_String (Taken.Refusal) & LF);
         return 1;
      end if;
      if not Start.Continues
        and then Length (Start.Run_Name) > 0
        and then not
          (Taken.Claimed.Registered
           and then Env.Registry.Replace_Name
                      (To_String (Taken.Claimed.Id),
                       To_String (Start.Run_Name)))
      then
         Complain
           (Env,
            "warning: cannot record the name of "
            & To_String (Taken.Claimed.Id) & LF);
      end if;
      if not Start.Continues
        and then Length (Settings.Records_Root) > 0
        and then not Inspection.Has_Parent (Parent)
      then
         Note_Unfinished
           (Env, Settings, To_String (Pipeline.Name), Start.Input);
      end if;
      return Run_Claimed
        (Env, Pipeline, Settings, Start, Copies, Taken.Claimed, Runner,
         Selection, Parent, Depth, Attended, Deferred, Wait_Limit,
         Wait_For_Quota);
   end Run_To_The_End;

   --  Runs Pipeline, which was written in File, with the runner the
   --  configuration and the kind of run ask for, or says why it cannot.
   function Start_Run
     (Env         : Environment;
      Pipeline    : Resolved.Pipeline;
      File        : String;
      Settings    : Configs.Config;
      Start       : Beginning;
      Selection   : Selections.Selection;
      Parent      : Inspection.Parent_Link;
      Depth       : Positive;
      Interactive : Boolean;
      Unattended  : Boolean;
      Wait_Limit  : Duration;
      Wait_For_Quota : Boolean) return Exit_Code
   is
      Copies : constant Definition_Copies.Copy_Vectors.Vector :=
        Definition_Copies.Collect (Env.Files.all, Pipeline, File);

      --  A run asks by question unless it runs in a terminal or is
      --  unattended, and when it has a record to wait in.
      Asks      : constant Boolean :=
        not Interactive and then not Unattended
        and then Length (Settings.Records_Root) > 0;
      --  Only an unattended run has to be told to wait for a quota.
      Waits_For_Quota : constant Boolean :=
        not Unattended or else Wait_For_Quota;
      Deferred  : aliased Deferred_Escalation;
      Waiting   : access Deferred_Escalation;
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
               "error: --interactive needs the process runner, not a "
               & "scripted one" & LF);
            return 1;
         end if;
         declare
            Problems : constant Lists.Vector :=
              Interactive_Harnesses.Problems (Pipeline);
         begin
            for Problem of Problems loop
               Complain (Env, "error: " & To_String (Problem) & LF);
            end loop;
            if not Problems.Is_Empty then
               return 1;
            end if;
         end;
         declare
            Runner : aliased Interactive_Runners.Interactive_Runner
              (Env.Sessions, Env.Terminal, Env.Files, Env.Registry);
         begin
            Runner.Home := Interactive_Runners.Home_Of (Env.Vars.all);
            return Run_To_The_End
              (Env, Pipeline, Settings, Start, Copies, Runner, Selection,
               Parent, Depth, Runner'Unchecked_Access,
               Wait_For_Quota => Waits_For_Quota);
         end;
      end if;
      if Settings.Runner = Configs.Process_Runner then
         declare
            Runner : Process_Runners.Process_Runner
              (Env.Sessions, Env.Files, Env.Registry);
         begin
            Runner.Escalation := To_Person;
            Runner.Keeps_Sessions := Waits_For_Quota;
            Runner.Times := Env.Times.all'Unchecked_Access;
            Runner.Home := Interactive_Runners.Home_Of (Env.Vars.all);
            if Start.Continues and then Start.From.Pending.Found then
               Runner.Go_On_With
                 (To_String (Start.From.Id), Start.From.Pending.Value);
            end if;
            return Run_To_The_End
              (Env, Pipeline, Settings, Start, Copies, Runner, Selection,
               Parent, Depth, Deferred => Waiting, Wait_Limit => Wait_Limit,
               Wait_For_Quota => Waits_For_Quota);
         end;
      end if;
      declare
         Script : constant Scripted_Runners.Script_Results.Result :=
           Scripted_Runners.Load
             (Env.Files.all, To_String (Settings.Script));
      begin
         if not Scripted_Runners.Script_Results.Is_Success (Script) then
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
              (Env, Pipeline, Settings, Start, Copies, Runner, Selection,
               Parent, Depth, Deferred => Waiting, Wait_Limit => Wait_Limit,
               Wait_For_Quota => Waits_For_Quota);
         end;
      end;
   end Start_Run;

   --  The level of a run that Parent started: 1 and the number of recorded
   --  runs above it, at most as deep as runs nest.
   function Depth_Below
     (Env : Environment; Parent : Inspection.Parent_Link) return Positive
   is
      Above : Unbounded_String := Parent.Execution;
      Depth : Positive := 1;
   begin
      while Depth < Children.Deepest and then Length (Above) > 0 loop
         declare
            Summary : constant JSON.Value :=
              Recorded_Summary (Env, To_String (Above));
         begin
            exit when JSON.Kind_Of (Summary) /= JSON.JSON_Object;
            Depth := Depth + 1;
            Above := To_Unbounded_String
              (Json_Lines.Text_Member
                 (Json_Lines.Object_Member (Summary, "parent"),
                  "execution"));
         end;
      end loop;
      return Depth;
   end Depth_Below;

   --  Why the run of Summary failed, as `<kind>: <message>`; nothing when it
   --  did not fail.
   function Recorded_Failure
     (Summary : JSON.Value) return Synapse.Core.Optional_Text.Option
   is
      Failure : constant JSON.Value :=
        Json_Lines.Object_Member
          (Json_Lines.Object_Member (Summary, "state"), "failure");
   begin
      return
        (if Json_Lines.Text_Member (Summary, "status") = "failed"
         then Synapse.Core.Optional_Text.Of_Value
                (To_Unbounded_String
                   (Json_Lines.Text_Member (Failure, "kind") & ": "
                    & Json_Lines.Text_Member (Failure, "message")))
         else Synapse.Core.Optional_Text.None);
   end Recorded_Failure;

   --  Holds the record of the run Id and reads what it goes on with. Refusal
   --  says why it cannot go on, and is empty when it can.
   procedure Take_Up
     (Env      : Environment;
      Settings : Configs.Config;
      Id       : String;
      Start    : out Beginning;
      Refusal  : out Unbounded_String)
   is
      procedure Refuse (Why : String) is
      begin
         Refusal := To_Unbounded_String (Why);
      end Refuse;
   begin
      Start := (Continues => True, others => <>);
      Refusal := Null_Unbounded_String;
      if Length (Settings.Records_Root) = 0 then
         Refuse
           ("--continue needs a work directory; set "
            & Configs.Work_Dir_Key);
         return;
      end if;
      Env.Registry.Open (To_String (Settings.Records_Root));
      if not Clients.Is_Recorded (Env, Id) then
         Refuse ("no execution " & Id);
         return;
      end if;
      --  A program that knows no lock can still be running it. Holding its
      --  record would make it look as if it were gone.
      if Env.Registry.Is_Held (Id) = Registry_Store.Unknown then
         declare
            Summary : constant JSON.Value := Recorded_Summary (Env, Id);
         begin
            if Json_Lines.Text_Member (Summary, "status") = "running"
              and then Clients.Is_There
                         (Env, To_String (Settings.Records_Root), Id,
                          Summary)
            then
               Refuse (Id & " is still running");
               return;
            end if;
         end;
      end if;
      case Env.Registry.Hold (Id) is
         when Registry_Store.Held   => null;
         when Registry_Store.Taken  =>
            Refuse ("another program holds " & Id);
            return;
         when Registry_Store.Failed =>
            Refuse ("the record of " & Id & " cannot be held");
            return;
      end case;

      declare
         Summary : constant JSON.Value := Recorded_Summary (Env, Id);
         Events  : constant Registry_Store.Maybe_Content :=
           Env.Registry.Read_Events (Id);
      begin
         if JSON.Kind_Of (Summary) /= JSON.JSON_Object then
            Refuse (Id & " cannot be continued: its record cannot be read");
            return;
         end if;
         declare
            Read : constant Continuations.Continuation_Results.Result :=
              Continuations.Read
                (Summary,
                 (if Events.Found then To_String (Events.Value) else ""),
                 Env.Registry.Read_Waiting (Id),
                 Held => False);
         begin
            if not Continuations.Continuation_Results.Is_Success (Read) then
               Refusal := Continuations.Continuation_Results.Error (Read);
               return;
            end if;
            Start.From := Continuations.Continuation_Results.Value (Read);
            Start.From.Id := To_Unbounded_String (Id);
            Start.Failure := Recorded_Failure (Summary);
         end;
      end;
   end Take_Up;

   --  Goes on with the run Id, which is over without having completed, with
   --  the definitions as they are now, or says why it cannot. Its record is
   --  changed only when it can.
   function Continue_Run
     (Env         : Environment;
      Given       : Configs.Config;
      Id          : String;
      Interactive : Boolean;
      Unattended  : Boolean;
      Wait_Limit  : Duration;
      Wait_For_Quota : Boolean) return Exit_Code
   is
      Settings : Configs.Config := Given;
      Start    : Beginning;
      Refusal  : Unbounded_String;
      Loaded   : Boolean;
      Pipeline : Resolved.Pipeline;
      File     : Unbounded_String;
   begin
      Take_Up (Env, Settings, Id, Start, Refusal);
      if Length (Refusal) > 0 then
         Complain (Env, "error: " & To_String (Refusal) & LF);
         return 1;
      end if;
      if not Env.Files.Is_Directory (To_String (Start.From.Directory)) then
         Complain
           (Env,
            "error: " & Id & " cannot be continued: its folder "
            & To_String (Start.From.Directory) & " is gone" & LF);
         return 1;
      end if;
      Settings.Working_Directory := Start.From.Directory;
      Loading.Load
        (Env, To_String (Start.From.Pipeline), Loaded, Pipeline, File,
         Selection => Start.From.Selection);
      if not Loaded then
         return 1;
      end if;
      declare
         Held        : constant Registry_Store.Maybe_Content :=
           Env.Registry.Read_Description (Id);
         Parsed      : constant JSON.Parse_Result :=
           (if Held.Found then JSON.Parse (To_String (Held.Value))
            else (Ok => False, others => <>));
         Differences : constant Lists.Vector :=
           Continuations.Differences
             ((if Parsed.Ok then Parsed.Item else JSON.Null_Value),
              Pipeline);
      begin
         if not Differences.Is_Empty then
            Complain
              (Env,
               "error: " & Id & " cannot be continued: the steps or edges "
               & "of pipeline " & To_String (Pipeline.Name)
               & " are not those it began with" & LF);
            for Difference of Differences loop
               Complain (Env, "error: " & To_String (Difference) & LF);
            end loop;
            return 1;
         end if;
      end;
      if Start.From.Run.Status = States.Asking then
         declare
            Problem : constant String :=
              Engine.Question_Problem (Pipeline, Start.From.Run);
         begin
            if Problem /= "" then
               Complain
                 (Env,
                  "error: " & Id & " cannot be continued: " & Problem & LF);
               return 1;
            end if;
         end;
      end if;
      --  A session is gone on with only where a person can answer it, and by
      --  the harness that has it.
      if Start.From.Pending.Found
        and then (Interactive or else Unattended
                  or else Settings.Runner /= Configs.Process_Runner
                  or else not Runs_On
                                (Pipeline,
                                 To_String (Start.From.Run.Current_Step),
                                 Start.From.Pending.Value.Harness))
      then
         Start.From.Pending := Waits.Wait_Options.None;
      end if;
      return Start_Run
        (Env, Pipeline, To_String (File), Settings, Start,
         Start.From.Selection, Start.From.Parent,
         Depth_Below (Env, Start.From.Parent), Interactive, Unattended,
         Wait_Limit, Wait_For_Quota);
   end Continue_Run;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Name       : Unbounded_String;
      Input_Path : Unbounded_String;
      Has_Input  : Boolean := False;
      Wanted_Id  : Unbounded_String;
      Has_Id     : Boolean := False;
      Run_Name   : Unbounded_String;
      Has_Name   : Boolean := False;
      Continued  : Unbounded_String;
      Has_Continued : Boolean := False;
      Interactive : Boolean := False;
      Unattended : Boolean := False;
      Wait_For_Quota : Boolean := False;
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
            elsif Arg = "--wait-for-quota" then
               if Wait_For_Quota then
                  return Usage_Error (Env, Usage);
               end if;
               Wait_For_Quota := True;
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
            elsif Arg = "--continue" then
               if Has_Continued or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               Has_Continued := True;
               I := I + 1;
               Continued := Args (I);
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
      --  The record of a run that is continued has what these would say.
      if Has_Continued
        and then (Length (Name) > 0 or else Has_Input or else Has_Data
                  or else Has_Id or else Has_Name or else Has_Parent
                  or else Has_Depth or else Flags.Harness.Found
                  or else Flags.Model.Found or else Flags.Effort.Found)
      then
         Complain
           (Env,
            "error: --continue goes only with --unattended, --interactive "
            & "or --wait-limit" & LF);
         return Usage_Error (Env, Usage);
      end if;
      if (Length (Name) = 0 and then not Has_Continued)
        or else (Interactive and then Unattended)
        or else (Has_Limit and then (Interactive or else Unattended))
      then
         return Usage_Error (Env, Usage);
      end if;
      if Wait_For_Quota and then not Unattended then
         Complain
           (Env,
            "error: --wait-for-quota goes only with --unattended; any other "
            & "run waits for a quota by itself" & LF);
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
            if Has_Continued then
               return Continue_Run
                 (Env, Settings, To_String (Continued), Interactive,
                  Unattended, Wait_Limit, Wait_For_Quota);
            end if;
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
               return Start_Run
                 (Env, Pipeline, To_String (File), Settings,
                  (Continues => False,
                   Input     => Input,
                   Wanted    => Wanted_Id,
                   Run_Name  => Run_Name),
                  Picked, Parent, Depth, Interactive, Unattended,
                  Wait_Limit, Wait_For_Quota);
            end;
         end;
      end;
   end Run;

end Synapse.Pipeline.Commands.Run;
