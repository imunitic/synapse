with Synapse.Core.JSON;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.States;

--  The state machine: where a pipeline goes next. Advance and Answer_Question
--  are the operations that understand a transition, and Execute_Step runs a
--  session and ends with Advance. Everything else, running to the end or doing
--  one step at a time for a caller that keeps the state, only decides whether
--  to ask for another.
--
--  One call takes a run whose status is Running and runs its current step:
--    * it fails the run, before starting, when the run has already taken as
--      many steps as the pipeline's Max_Steps, else the configuration,
--      allows, not counting those an edge with While_Decreasing started on
--      its own;
--    * the step's session is asked of the runner, and is asked again, up to
--      the step's `Retries` more times, after an execution error or a result
--      that failed its checks; a quota that is used up is not asked again,
--      since asking at once fails the same way, and neither is a session
--      that changed a repository it had to leave alone, since another would
--      start from what it left;
--    * a result's checks are its outcome, which must be one the step
--      declares, and its `data`, which must match what the step declares
--      (see Synapse.Pipeline.Step_Data); a result that fails them is a
--      result_contract_failure, and the next attempt is told its problems;
--    * the edges leaving the step are tried in the order written (see
--      Synapse.Pipeline.Routing): the first to fire sends the run along it,
--      and the first to ask leaves the run asking, at the step it has just
--      finished; when none does either, the run goes on to the next step
--      declared, and past the last one it is completed.
--
--  A failure of any kind returns the run as it was, marked failed and saying
--  why, with nothing taken from the session that failed: the step it
--  happened in is where a caller starts again. Only a step that gave a result
--  and was routed, or a question that was answered, moves the run on, and
--  then every part of the new state changes together. The exception is a
--  guard that fails after a no given without the state from before the step:
--  see Answer_Question.

package Synapse.Pipeline.Engine is

   use type States.Run_Status;

   --  What follows a step that gave Output: the routing alone, with no
   --  session. Output is held to the step's outcomes and data; one that
   --  breaks them fails the run with result_contract_failure. Output, as
   --  given, is what the guards read and what the run holds as its previous
   --  output, the next step's input. The first edge leaving the step to fire
   --  sends the run along it, counted in `Fired`; the first to ask leaves the
   --  run asking, with the step counted as run and no edge fired; when none
   --  does either, the run goes on to the next step declared, and past the
   --  last one it is completed. A guard that fails, or a run at a step the
   --  pipeline does not have, returns the run as it was, marked failed.
   --  Execute_Step ends with this, so a caller that runs the session itself
   --  routes exactly as a run does.
   function Advance
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Output   : Synapse.Core.JSON.Value) return States.State
   with Pre => Run.Status = States.Running;

   --  Why what Run asks is not a question Pipeline can have put to it; empty
   --  when it is one. The edge asked about leaves the run's step and has the
   --  ends and the `Max_Extensions` the question gives, and the extension is
   --  the one after those the edge has used, within that number.
   function Question_Problem
     (Pipeline : Resolved.Pipeline; Run : States.State) return String
   with Pre => Run.Status = States.Asking;

   --  What follows the answer to what Run asks.
   --
   --  Yes: the run goes along the edge asked about, which is counted in
   --  `Fired`, and in `Extensions` when it has `While_Decreasing`; its next
   --  value is compared with the one in the previous output. The step run
   --  this starts counts against the step ceiling.
   --
   --  No: the routing goes on, over the same previous output, with the edges
   --  written after the one asked about, so the run may go along one, ask
   --  again, fail on a guard, or go on to the next step declared.
   --
   --  A run at a step the pipeline does not have, or asking about an edge
   --  that does not leave its step, is returned marked failed.
   --
   --  An asking state no longer has what its step was run with, so the run a
   --  failed guard returns here is Run, marked failed: its previous output is
   --  that step's result, and the step is counted as run.
   function Answer_Question
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Yes      : Boolean) return States.State
   with Pre => Run.Status = States.Asking;

   --  The same, for a caller that has Before, the state the step asked about
   --  was run from: a guard that fails after a no returns Before, marked
   --  failed, as Advance does.
   function Answer_Question
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Yes      : Boolean;
      Before   : States.State) return States.State
   with Pre => Run.Status = States.Asking;

   --  The run, failed for having taken as many steps as it may,
   --  when its status is Running and it has; otherwise the run unchanged.
   --  Execute_Step does this before it starts a session.
   function Hold_To_Ceiling
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config) return States.State;

   function Execute_Step
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config;
      Runner   : in out Session_Runner.Runner'Class) return States.State
   with Pre => Run.Status = States.Running;

end Synapse.Pipeline.Engine;
