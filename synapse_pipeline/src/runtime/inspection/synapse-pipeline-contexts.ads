with Synapse.Core.JSON;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.States;

--  The run, held where its own task can change it and another can read it.
--  The task that runs the pipeline starts the context, publishes each new
--  state and records what happens; the task that answers questions takes a
--  snapshot and works from that, so what it reads never changes under it and
--  nothing it does reaches the run.

package Synapse.Pipeline.Contexts is

   protected type Execution_Context is

      --  Begins the context: the run's identity, the description of the
      --  pipeline it executes, which stays as given, where it starts and the
      --  run that started it, if one did. First_Event numbers the first event
      --  it records, after those a continued run has already recorded. Started
      --  is when the run first began, empty when that is not known.
      procedure Start
        (Id          : String;
         Description : Synapse.Core.JSON.Value;
         Initial     : States.State;
         Parent      : Inspection.Parent_Link := (others => <>);
         First_Event : Positive := 1;
         Started     : String := "");

      --  The run has a new state. Ended is when it ended, empty while it goes
      --  on.
      procedure Publish (Item : States.State; Ended : String := "");

      --  Records an event after the ones before it. Past Max_Events the
      --  oldest is forgotten.
      procedure Record_Event
        (Kind, Step : String; Detail : Synapse.Core.JSON.Value);

      --  Whether the run is waiting for a person or a quota, or is held.
      procedure Set_Attention (Item : Inspection.Attention);

      --  Which call of the agent is open in the run's session, if one is.
      procedure Set_Command (Item : Inspection.Running_Command);

      --  A copy of the run as it is now.
      function Current return Inspection.Snapshot;

   private
      Data : Inspection.Snapshot;
      Next : Positive := 1;
   end Execution_Context;

end Synapse.Pipeline.Contexts;
