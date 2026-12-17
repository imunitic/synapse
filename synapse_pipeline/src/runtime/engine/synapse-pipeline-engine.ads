with Synapse.Core.JSON;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.States;

--  The state machine: where a pipeline goes next. Advance, Answer_Question
--  and Instruct are the operations that understand a transition, and
--  Execute_Step and Continue_Step run a session and route its result as
--  Advance does. Everything else, running to the end or doing one step at a
--  time for a caller that keeps the state, only decides whether to ask for
--  another.
--
--  One call takes a run whose status is Running and runs its current step:
--    * it fails the run, before starting, when the run has already taken as
--      many steps as the pipeline's Max_Steps, else the configuration,
--      allows, if either sets a limit, and what a person has allowed beyond
--      it (see Allow_More_Steps); this does not count the steps an edge with
--      While_Decreasing started on its own, and counts each set of
--      instructions a person gave a step that had ended;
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
--      declared that is not a handler, and past the last one it is
--      completed.
--
--  A step with `Pipeline` runs in two phases. It first asks the child
--  runner to run that pipeline as a child run of its own, and waits for it;
--  then its own session, the conversion session, is told how the child
--  ended in place of the previous step's result, and ends with one of the
--  step's own outcomes, routed as any other. A child that failed is run
--  again in the next attempt while the step has attempts left; on the last
--  one it fails the step, unless the step has `On_Fail => Continue`, when
--  the conversion session is told the failure instead. A child that used up
--  its quota fails the step at once. A child that completed is kept: a
--  conversion session that fails, or gives a result that fails its checks,
--  is asked again with the same child, as an ordinary step's session is.
--  When `Pipeline` is a choice, the pipeline is picked once per visit, before
--  the first attempt and without a session, so every attempt runs the same
--  one.
--
--  An edge with Ask asks before it is taken at all. The answer is to take
--  it, or instructions for the step's agent: Continue_Step then runs one
--  more session of the same visit, which is told the instructions and its
--  last result, and its new result is routed as any other.
--
--  A step that fails with execution_error, result_contract_failure or
--  repository_changed, after its retries, is caught when it has a handler:
--  the step its own `On_Fail` names, else the one the pipeline's names. The
--  run then goes on, running, at the handler, holding the failure it caught
--  and, as its previous output, the result the failed step was given; the
--  failed visit counts as a step run. A handler runs only so: the routing
--  never goes on to a handler as the next step declared, but past it. A
--  handler that takes none of its edges fails the run with the failure it
--  caught, and a handler that fails fails the run, with its own failure.
--  quota_exhausted and ceiling_reached are never caught. See Catch.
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
   --  does either, the run goes on to the next step declared that is not a
   --  handler, and past the last one it is completed, except at a handler,
   --  where the run fails with the failure the handler caught. A guard that
   --  fails, or a run at a step the pipeline does not have, returns the run
   --  as it was, marked failed. Advance does not catch a failure: see Catch.
   --  Execute_Step ends with this, so a caller that runs the session itself
   --  routes exactly as a run does.
   function Advance
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Output   : Synapse.Core.JSON.Value) return States.State
   with Pre => Run.Status = States.Running;

   --  Why what Run asks is not a question Pipeline can have put to it; empty
   --  when it is one. The edge asked about leaves the run's step and has the
   --  ends the question gives. For an Ask question the edge has Ask. For an
   --  extension question it has no Ask, it has the `Max_Extensions` the
   --  question gives, and the extension is the one after those the edge has
   --  used, within that number.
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
   --  Yes to an Ask question takes the edge as the routing would have: an
   --  edge with `While_Decreasing` is counted in `Uncounted_Steps`, not in
   --  `Extensions`. An Ask question is not answered with no; that returns
   --  the run failed. Its other answer is instructions: see Instruct.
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

   --  Run, which asks whether to take an Ask edge, as it goes on at the same
   --  step after a person gave the step instructions: running, the step's
   --  visit not yet counted again, and one more set of instructions counted.
   function Instruct
     (Pipeline : Resolved.Pipeline; Run : States.State) return States.State
   with Pre => Run.Status = States.Asking and then Run.Asked.Ask;

   --  Instruct, then one session that continues the step with Instructions,
   --  routed as Execute_Step routes. Before is the state the step was run
   --  from, Attempt the attempt the run routed on. The instructed run is
   --  held to the ceiling first; one that is over it returns Before, with the
   --  instructions counted, marked failed. The session is not retried: a
   --  failure, a result that fails its checks, or a guard that fails on the
   --  result, returns Before, marked failed. Child is the child run a pipeline
   --  step's session reported on, so the continued session keeps it; no
   --  child run is started again, so Children is not used.
   function Continue_Step
     (Pipeline     : Resolved.Pipeline;
      Run          : States.State;
      Before       : States.State;
      Instructions : String;
      Attempt      : Positive;
      Settings     : Configs.Config;
      Runner       : in out Session_Runner.Runner'Class;
      Child        : Sessions.Child_Report := (Present => False);
      Children     : access Child_Runs.Child_Runner'Class := null)
      return States.State
   with Pre => Run.Status = States.Asking and then Run.Asked.Ask;

   --  Run, failed, sent to the handler of the step it failed at, as the
   --  package comment says; Run unchanged when no handler catches it. It is
   --  caught when its kind is execution_error, result_contract_failure or
   --  repository_changed, its current step is a step of Pipeline that is not
   --  a handler, and that step has a handler. The run returned is running at
   --  the handler, holding the failure caught, in the visit after
   --  Run.Steps_Run, with Child, the id of a failed child run, or empty;
   --  that visit counts as run. Its previous output is unchanged, the result
   --  the failed step was given; what it asked and compared is cleared.
   function Catch
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Child    : String := "") return States.State
   with Pre => Run.Status = States.Failed;

   --  The run, failed for having taken as many steps as it may,
   --  when its status is Running and it has; otherwise the run unchanged.
   --  Execute_Step does this before it starts a session.
   function Hold_To_Ceiling
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config) return States.State;

   --  Run, with as many steps allowed from here on as its ceiling is: what
   --  follows a person's yes to a run that has taken as many as it may.
   function Allow_More_Steps (Run : States.State) return States.State;

   --  Runs the run's current step, as the package comment says, and routes its
   --  result as Advance does. Children runs the child run of a step with
   --  `Pipeline`, whose request has the step, its visit, the attempt and the
   --  data its input is filled from, and how its pipeline was picked; without
   --  one, such a step fails with an execution error. So does a step with a
   --  choice one of whose conditions cannot be evaluated or gives neither true
   --  nor false, before any child run or session. A step without `Pipeline`
   --  never uses Children. A failure the step ends with is passed through
   --  Catch, with the id of the child run when it is a child's that failed, so
   --  a step with a handler goes on at the handler. Continue_Step does the
   --  same with its failures.
   --
   --  First_Attempt numbers the step's first attempt. A continued run gives
   --  the one after those its visit has already had; the step has all its
   --  `Retries` all the same. Reported is the child run that the session of
   --  that first attempt was already told of, when the session goes on after a
   --  question: the attempt then starts no child run, however Reported ended.
   function Execute_Step
     (Pipeline      : Resolved.Pipeline;
      Run           : States.State;
      Settings      : Configs.Config;
      Runner        : in out Session_Runner.Runner'Class;
      Children      : access Child_Runs.Child_Runner'Class := null;
      First_Attempt : Positive := 1;
      Reported      : Sessions.Child_Report := (Present => False))
      return States.State
   with Pre => Run.Status = States.Running;

end Synapse.Pipeline.Engine;
