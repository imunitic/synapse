with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Earlier_Tries;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.States;

--  One agent session as the engine asks for it and as it comes back: what the
--  runner is given to run, and what it hands back, a result that has already
--  been checked or the reason there is none.

package Synapse.Pipeline.Sessions is

   use type Failures.Failure_Kind;

   --  What a harness reported about a session, where it reported anything.
   type Usage_Report is record
      Reported        : Boolean := False;
      Input_Tokens    : Natural := 0;
      Output_Tokens   : Natural := 0;

      --  How long the session took, as the runner measured it.
      Elapsed_Seconds : Natural := 0;
   end record;

   --  The child run a pipeline step's session reports on: how it ended,
   --  with its execution id. Not present for an ordinary session.
   type Child_Report (Present : Boolean := False) is record
      case Present is
         when True  => Ended : Child_Runs.Child_Result;
         when False => null;
      end case;
   end record;

   --  Everything a session is run from. The step says what to do and how;
   --  the rest is the run's state and settings, which are the same however
   --  the session is run.
   type Session_Request is record
      Step            : Resolved.Step;
      Initial_Input   : Synapse.Core.JSON.Value;
      Previous_Output : Synapse.Core.JSON.Value;
      Settings        : Configs.Config;

      --  The name of the pipeline the run is of.
      Pipeline        : Ada.Strings.Unbounded.Unbounded_String;

      --  The pipeline's `Input` declaration, null when it has none: the
      --  prompt then writes the input as a list of the declared fields.
      Declared_Input  : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;

      --  The problems with the answer the step's previous attempt gave, its
      --  outcome or its data, that made the engine refuse it; empty on a
      --  first attempt and after a session that gave no answer.
      Refused         : Synapse.Core.Text_Lists.Vector;

      --  How long the session may take: the step's own limit, else the
      --  configuration's; 0 for no limit.
      Timeout_Seconds : Natural := 0;

      --  How long the session may be silent, settled the same way: with no
      --  command running, and with one. A session in a terminal has neither
      --  limit, since a person sits in front of it.
      Idle_Seconds    : Positive := Configs.Default_Idle_Timeout;
      Command_Seconds : Positive := Configs.Default_Command_Timeout;

      --  Which try this is for the step, from 1.
      Attempt         : Positive := 1;

      --  Which step of the run this is, from 1. A step the run comes back to
      --  has a new one each time, so it tells every session of the run apart.
      Visit           : Positive := 1;

      --  The execution the session belongs to, which its transcript is kept
      --  under; empty when there is no record to keep one in.
      Execution_Id    : Ada.Strings.Unbounded.Unbounded_String;

      --  What a person told the step to do after its last result, when the
      --  session continues the step; nothing for an ordinary session.
      Instructions    : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None;

      --  The step's last result, which the instructions answer; null for an
      --  ordinary session.
      Last_Result     : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;

      --  The child run of a pipeline step, for its conversion session: the
      --  prompt reports on it in place of the previous step's result. Not
      --  present for an ordinary session.
      Child           : Child_Report;

      --  The failure the step caught, when the step is a handler the run
      --  was sent to: the prompt reports it. Not present otherwise.
      Caught          : States.Caught_Failure;

      --  What the earlier sessions of the same visit asked and were answered
      --  or instructed, and whether one was interrupted: the prompt tells it.
      --  Empty for a visit's first session and when there is no record to read
      --  it from.
      Earlier         : Earlier_Tries.Report;

      --  Whether the session goes on after the quota it had used up has
      --  reset: the same request was run before and failed for that.
      After_Quota     : Boolean := False;
   end record;

   --  The request to run Item as the next session of the run in State, for
   --  a pipeline whose `Input` declaration is Declared_Input. Refused holds
   --  the problems with the previous attempt's answer, when the engine
   --  refused one.
   function Request_For
     (Item           : Resolved.Step;
      Run            : States.State;
      Settings       : Configs.Config;
      Attempt        : Positive := 1;
      Declared_Input : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Refused        : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector) return Session_Request;

   --  What a session came to: a result that passed the envelope's checks, or
   --  a failure. A runner never reports that the ceiling was reached; only the
   --  engine counts steps.
   type Session_Result (Succeeded : Boolean := False) is record
      Usage      : Usage_Report;

      --  The file the session's transcript was kept in, when it was kept.
      Transcript : Synapse.Core.Optional_Text.Option;

      case Succeeded is
         when True =>
            Result  : Envelopes.Envelope;

         when False =>
            Failure : Failures.Failure;
      end case;
   end record;

   --  A successful session with the result Item.
   function Success
     (Item       : Envelopes.Envelope;
      Used       : Usage_Report := (others => <>);
      Transcript : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None) return Session_Result;

   --  A failed session with the failure Item.
   function Failed
     (Item       : Failures.Failure;
      Used       : Usage_Report := (others => <>);
      Transcript : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None) return Session_Result
   with Pre => Item.Kind /= Failures.Ceiling_Reached;

end Synapse.Pipeline.Sessions;
