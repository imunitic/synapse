with Ada.Calendar;
with Ada.Strings.Unbounded;

with Synapse.Pipeline.Quota_Resets;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Session_Watches;
with Synapse.Pipeline.Sessions;

--  A runner that waits for a used-up quota. When a session of its inner
--  runner fails as `quota_exhausted`, it waits until the quota has reset and
--  asks the inner runner again, with After_Quota in the request, for as long
--  as the quota is the failure. Whoever asked sees one session, so the wait
--  uses none of the step's retries.
--
--  It waits until After_Reset past the moment the harness named (see
--  Quota_Resets), or for Without_Reset when it named none or one that cannot
--  be read. The end is a time of day, so it is the same however long the
--  machine sleeps meanwhile. The recorder is told when the wait begins and
--  when it is over.
--
--  While it waits it reads the request in the run's record, `pause.json` (see
--  Waits), every Poll. One that lets the run go on ends the wait at once, also
--  when nobody had paused the run. One to pause holds the run, however long
--  the quota takes, until it may go on, and the inner runner is then asked at
--  once. Either is removed once it is read.

package Synapse.Pipeline.Quota_Runners is

   --  How long after the moment a quota resets the wait ends.
   After_Reset : constant Duration := 60.0;

   --  How long the wait is when that moment is not known.
   Without_Reset : constant Duration := 1_800.0;

   --  Told when a wait begins, so that it can say so to a person watching the
   --  run's progress.
   type Listener is limited interface;

   --  Step waits until Until_Time, as Timestamps writes it. Id is the
   --  execution whose record can end the wait, or empty when there is none.
   procedure Quota_Waiting
     (L : in out Listener; Step, Until_Time, Id : String) is abstract;

   --  A runner that waits out used-up quotas of its inner runner.
   type Quota_Runner
     (Inner    : not null access Session_Runner.Runner'Class;
      Recorder : not null access Recorders.Recorder;
      Zones    : not null access Quota_Resets.Zones'Class)
   is limited new Session_Runner.Runner with record
      --  The execution whose record can ask for a pause; empty when there is
      --  no record, and then nothing ends a wait but the time.
      Id    : Ada.Strings.Unbounded.Unbounded_String;

      --  Whether it waits at all. When it does not, what the inner runner
      --  answers is the answer.
      Waits : Boolean := True;

      --  Who is told of each wait, if anybody.
      Told  : access Listener'Class;

      --  What says which time it is.
      Clock : not null Session_Watches.Time_Source :=
        Ada.Calendar.Clock'Access;

      --  How often it looks at the clock and at the request while it waits.
      Poll  : Duration := 1.0;
   end record;

   --  Runs the session with the inner runner, waiting and asking again while
   --  its quota is used up.
   overriding
   function Run_Session
     (R       : in out Quota_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result;

end Synapse.Pipeline.Quota_Runners;
