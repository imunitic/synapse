with Synapse.Pipeline.Interactive_Runners;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Session_Watches;

--  Tells a run's record when an interactive session starts and stops waiting
--  for a person, and which call of the agent is open in a headless one, so
--  that the run says so to whoever asks.

package Synapse.Pipeline.Recording_Observers is

   --  Passes what an observer or listener is told on to the recorder.
   type Recording_Observer
     (Recorder : not null access Recorders.Recorder)
   is limited new Interactive_Runners.Attention_Observer
     and Session_Watches.Call_Listener with null record;

   --  The session of Step waits for a person, with Reason.
   overriding
   procedure Waiting
     (O : in out Recording_Observer; Step, Reason : String);

   --  The agent of Step is working again.
   overriding
   procedure Resumed (O : in out Recording_Observer; Step : String);

   --  Records Call as the open command.
   overriding
   procedure Call_Open
     (O : in out Recording_Observer; Call : Session_Watches.Running_Call);

   --  Records that no command is open.
   overriding
   procedure Call_Ended (O : in out Recording_Observer);

end Synapse.Pipeline.Recording_Observers;
