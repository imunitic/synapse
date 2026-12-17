with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Waits;

--  Whether a run that is over without having completed can go on, and from
--  where, worked out from its record. It reads no file and asks no process:
--  the caller brings what the record holds, and whether a program holds the
--  run.

package Synapse.Pipeline.Continuations is

   --  What a run goes on with.
   type Continuation is record
      Id         : Ada.Strings.Unbounded.Unbounded_String;
      Pipeline   : Ada.Strings.Unbounded.Unbounded_String;

      --  The folder its steps work in.
      Directory  : Ada.Strings.Unbounded.Unbounded_String;
      Started    : Ada.Strings.Unbounded.Unbounded_String;
      Selection  : Selections.Selection;
      Parent     : Inspection.Parent_Link;

      --  The state to go on from: Running, at the step to run again, or
      --  Asking, at the step that has finished. Before is the state that step
      --  was run from, and is meaningful only when Run is Asking.
      Run        : States.State;
      Before     : States.State;

      --  The number of the last event, 0 when there is none, and the first
      --  snapshot the run took of its folder, if it took one.
      Last_Event     : Natural := 0;
      First_Snapshot : Synapse.Core.Optional_Text.Option;

      --  The number of the last attempt that was started of the current
      --  visit, 0 for none. The current visit is that of Run's current step,
      --  the one that has finished when Run is Asking.
      Attempts   : Natural := 0;

      --  The snapshot the first session of that attempt took of the folder,
      --  if it took one.
      Visit_Snapshot : Synapse.Core.Optional_Text.Option;

      --  What the run waited for in that attempt, when there is a session to
      --  go on with: an agent's question, or, when Run is Asking, the edge.
      Pending    : Waits.Wait_Options.Option;

      --  The last child run the current visit started, if any.
      Child      : Synapse.Core.Optional_Text.Option;
   end record;

   --  The continuation, or why there is none, as one line that begins with
   --  the run's id.
   package Continuation_Results is new Synapse.Core.Results
     (Continuation, Ada.Strings.Unbounded.Unbounded_String);

   --  How the run goes on whose summary is Summary, whose `events.jsonl`
   --  holds Events and whose `waiting.json`, if there is one, holds Waiting.
   --  Held says whether a program holds the run.
   --
   --  A failure returns a run as it was before the failed step, so a failed
   --  run goes on from its own state. One that failed because nobody answered
   --  whether an edge may be taken goes on asking.
   --
   --  A line of Events that is not a whole event is left out, and so is a
   --  Waiting that is not a wait of the current visit's last attempt.
   function Read
     (Summary : Synapse.Core.JSON.Value;
      Events  : String;
      Waiting : Synapse.Core.Optional_Text.Option;
      Held    : Boolean) return Continuation_Results.Result;

   --  What keeps a state of the pipeline Recorded describes (see
   --  Descriptions) from fitting Now, one line for each difference: the names
   --  of the steps in order, and the ends and the While_Decreasing of each
   --  edge by position, since a state counts the edges by their position.
   --  Steps and edges count from 1. Everything else may differ. A Recorded
   --  that is no description is a difference too.
   function Differences
     (Recorded : Synapse.Core.JSON.Value;
      Now      : Resolved.Pipeline) return Synapse.Core.Text_Lists.Vector;

end Synapse.Pipeline.Continuations;
