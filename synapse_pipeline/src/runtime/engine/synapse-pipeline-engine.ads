with Synapse.Core.JSON;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.States;

--  The state machine: where a pipeline goes next. Advance is the one
--  operation that understands a transition, and Execute_Step runs a session
--  and ends with it. Everything else, running to the end or doing one step at
--  a time for a caller that keeps the state, only decides whether to ask for
--  another.
--
--  One call takes a run that is still going and runs its current step:
--    * it fails the run, before starting, when the run has already taken as
--      many steps as the pipeline's Max_Steps, else the configuration,
--      allows, not counting those an edge with While_Decreasing started;
--    * the step's session is asked of the runner, and is asked again, up to
--      the step's `Retries` more times, after an execution error or a result
--      that failed its checks; a quota that is used up is not asked again,
--      since asking at once fails the same way;
--    * a result's checks are its outcome, which must be one the step
--      declares, and its `data`, which must match what the step declares
--      (see Synapse.Pipeline.Step_Data); a result that fails them is a
--      result_contract_failure, and the next attempt is told its problems;
--    * the result's guards are tried in the order of the edges leaving the
--      step, and the first that holds sends the run along its edge; when none
--      does, the run goes on to the next step declared, and past the last one
--      it is completed.
--
--  A failure of any kind returns the run as it was, marked failed and saying
--  why, with nothing taken from the session that failed: the step it
--  happened in is where a caller starts again. Only a step that gave a result
--  and was routed moves the run on, and then every part of the new state
--  changes together.

package Synapse.Pipeline.Engine is

   use type States.Run_Status;

   --  What follows a step that gave Output: the routing alone, with no
   --  session. Output is held to the step's outcomes and data; one that
   --  breaks them fails the run with result_contract_failure. Output, as
   --  given, is what the guards read and what the run holds as its previous
   --  output, the next step's input. The edges leaving the step are tried in
   --  the order written and the first whose guard holds sends the run along
   --  its edge, counted in `Fired`; when none does, the run goes on to the
   --  next step declared, and past the last one it is completed. A guard
   --  that fails, or a run at a step the pipeline does not have, returns the
   --  run as it was, marked failed. Execute_Step ends with this, so a caller
   --  that runs the session itself routes exactly as a run does.
   function Advance
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Output   : Synapse.Core.JSON.Value) return States.State
   with Pre => Run.Status = States.Running;

   --  The run, failed for having taken as many steps as it may,
   --  when it is still going and has; otherwise the run unchanged.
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
