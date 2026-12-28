with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Results;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Routing;
with Synapse.Pipeline.Resolved;

--  Where a run of a pipeline has got to. It is all there is to know: a step
--  is run from a state and a snapshot, and a state is the answer. It holds
--  nothing that lives only in a process, so a caller can keep it between one
--  step and the next.
--
--    {"format": "synapse-pipeline-state/v1", "pipeline": "Name",
--     "status": "running" | "asking" | "completed" | "failed",
--     "current_step": "Name", "initial_input": ..., "previous_output": ...,
--     "fired": [n, ...], "steps_run": n,
--     "last_values": [null | n, ...], "uncounted_steps": n,
--     "extensions": [n, ...], "instructed": n, "extra_steps": n,
--     "asking": {"edge": n, "from": "Name", "to": "Name",
--                "extension": n, "max_extensions": n}
--             | {"edge": n, "from": "Name", "to": "Name", "ask": true},
--     "failure": null | {"kind", "step", "message", "reset"},
--     "caught": {"kind", "step", "visit", "message", "child": null | "id"}}
--
--  `last_values`, `uncounted_steps`, `extensions`, `instructed` and
--  `extra_steps` are there only when a run has any, `asking` exactly when the
--  status is `asking`, and `caught` only while the run is at the handler of a
--  failure it caught. `asking.edge` counts the pipeline's edges from 0. A
--  question about an edge with Ask has `"ask": true` and no extension members;
--  one about an extension has no `ask`.

package Synapse.Pipeline.States is

   Format : constant String := "synapse-pipeline-state/v1";

   --  A run that is asking has finished a step and waits for a yes or no
   --  before it is routed on: it is not over, and has no step to run yet.
   type Run_Status is (Running, Asking, Completed, Failed);

   --  Whether a run may take an edge once more than the edge's own limit
   --  lets it, or, for an edge with Ask, whether to take it at all.
   type Question is record
      --  An index into the pipeline's edges.
      Edge           : Positive := 1;

      --  The edge's ends.
      From           : Ada.Strings.Unbounded.Unbounded_String;
      To             : Ada.Strings.Unbounded.Unbounded_String;

      --  Which of the edge's extensions this would be, counted from 1, and
      --  how many it has; both 1 for a question about an edge with Ask.
      Extension      : Positive := 1;
      Max_Extensions : Positive := 1;

      --  Whether the edge has Ask, so the question is whether to take it.
      Ask            : Boolean := False;
   end record;

   --  A failure a handler caught: the run went on at the handler instead of
   --  failing.
   type Caught_Failure (Present : Boolean := False) is record
      case Present is
         when True =>
            --  Failure.Step is the step that failed.
            Failure : Failures.Failure;

            --  The failed step's visit: the run's count of steps run,
            --  counting the failed one.
            Visit   : Positive;

            --  The id of the failed child run of a pipeline step; empty
            --  when there is none.
            Child   : Ada.Strings.Unbounded.Unbounded_String;
         when False =>
            null;
      end case;
   end record;

   --  A run between two steps.
   type State is record
      Pipeline        : Ada.Strings.Unbounded.Unbounded_String;
      Status          : Run_Status := Running;

      --  The step to run next, or, while the run is asking, the step that
      --  has just finished; empty once the run is over.
      Current_Step    : Ada.Strings.Unbounded.Unbounded_String;

      --  What the run was started with, the same throughout.
      Initial_Input   : Synapse.Core.JSON.Value;

      --  The last step's result, null before any step has run.
      Previous_Output : Synapse.Core.JSON.Value;

      --  How many times each edge has fired, in the order of the pipeline's
      --  edges.
      Fired           : Routing.Count_Vectors.Vector;

      --  How many steps have run.
      Steps_Run       : Natural := 0;

      --  The value each edge with While_Decreasing last fired on, while the
      --  run stays at the edge's step.
      Last_Values     : Routing.Compared_Vectors.Vector;

      --  How many of the steps run, or about to run, the step ceiling does
      --  not count: those an edge with While_Decreasing started on its own.
      Uncounted_Steps : Natural := 0;

      --  How many extensions each edge with While_Decreasing has used, in
      --  the order of the pipeline's edges; an edge past the end has used
      --  none.
      Extensions      : Routing.Count_Vectors.Vector;

      --  How many times a person gave instructions to a step that had
      --  ended, which the step ceiling counts.
      Instructed      : Natural := 0;

      --  How many steps more than the step ceiling a person has allowed the
      --  run.
      Extra_Steps     : Natural := 0;

      --  What is asked; meaningful only when Status is Asking.
      Asked           : Question;

      --  Why the run failed; meaningful only when Status is Failed.
      Failure         : Failures.Failure;

      --  The failure the run is at the handler of; meaningful while the run
      --  is at that handler, running or asking there.
      Caught          : Caught_Failure;
   end record;

   --  The state a run starts in: at the first step that is not a handler,
   --  nothing yet fired.
   function Initial
     (Item : Resolved.Pipeline; Input : Synapse.Core.JSON.Value) return State
   with Pre => (for some S of Item.Steps => not S.Is_Handler);

   --  Whether the run is over.
   function Is_Terminal (Item : State) return Boolean is
     (Item.Status in Completed | Failed);

   --  The status as a run's brief and record give it: that of the state,
   --  except that a run that is asking is `running` to them.
   function Reported_Status (Item : State) return String;

   --  A question as the members of a state's `asking`, which counts the edge
   --  from 0.
   function Question_Members (Item : Question)
      return Synapse.Core.JSON.Member_Array;

   --  The state as the document in the package comment.
   function To_JSON (Item : State) return Synapse.Core.JSON.Value;

   --  The state document as text.
   function To_Text (Item : State) return String;

   --  What is wrong with a document, said by where in it.
   package State_Results is new Synapse.Core.Results
     (State, Ada.Strings.Unbounded.Unbounded_String);

   --  The state in Document, or what is wrong with it.
   function From_JSON
     (Document : Synapse.Core.JSON.Value) return State_Results.Result;

   --  The state in a text that is one state document.
   function Parse (Text : String) return State_Results.Result
   with Pre => Text'Last < Positive'Last;

end Synapse.Pipeline.States;
