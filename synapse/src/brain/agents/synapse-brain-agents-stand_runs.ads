with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Agents.Models;
with Synapse.Brain.Agents.Sleeps;
with Synapse.Ports.Clock;
with Synapse.Ports.Process_Runner;

--  The run that writes where a topic stands, while a session is at work on it
--  or when it ended: a model reads what is new in the transcript and carries
--  the stand on.
--
--  It needs neither the vault nor the lock of the sleep, and what it asks does
--  not count against the budget of the sleep runs.

package Synapse.Brain.Agents.Stand_Runs is

   --  How a run for a stand ended.
   type State is
     (
      --  There is a new stand.
      Written,

      --  The model found the stand still right.
      Unchanged,

      --  Nothing happened since the last write, so nobody was asked.
      Nothing_New,

      --  Another run was at work on the topic all the time.
      Held,

      --  The stand is as it was. The next run makes up for it.
      Failed);

   --  What a run for a stand came to.
   type Outcome is record
      State   : Stand_Runs.State := Failed;

      --  What went wrong, or "".
      Problem : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Brings the stand of the topic of Episode, a session of Harness, up to
   --  date with what happened since it was last written. Root is that of
   --  Store. When another run is at work on the topic it looks again every 2
   --  seconds, Tries times in all. It never raises.
   function Run
     (Root     : String;
      Harness  : Models.Asked_Harness;
      Episode  : String;
      Asked    : in out Sleeps.Model'Class;
      Runner   : in out Ports.Process_Runner.Runner'Class;
      Clock    : Ports.Clock.Clock'Class;
      Settings : Adapters.Brain_Settings.Settings;
      Tries    : Positive := 150) return Outcome;

end Synapse.Brain.Agents.Stand_Runs;
