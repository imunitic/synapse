with Synapse.Adapters.Conf_Files;
with Synapse.Core.Text_Lists;

--  The settings of the brain, read together so that every part of it goes by
--  the same values.

package Synapse.Adapters.Brain_Settings is

   --  Which fragment leaves a full list.
   type Eviction is (Oldest, Random);

   --  Which sleep runs once a day. Deep is the light one and then the one with
   --  a model.
   type Sleep_Kind is (Off, Light, Deep);

   --  The settings of the brain and of each of its parts.
   type Settings is record
      --  The brain as a whole.
      Enabled      : Boolean  := True;

      --  Fragments and pointers with prompts and results.
      Lookup       : Boolean  := True;

      --  A pinned fragment stops a command once, and any other one what is
      --  irreversible.
      Stop         : Boolean  := True;

      --  Actions that count as irreversible beside those that are known, each
      --  as the person writes it, such as `docker push`.
      Irreversible : Core.Text_Lists.Vector;

      Sleep        : Sleep_Kind := Light;

      Evict        : Eviction := Oldest;

      --  How many fragments the brain holds, the pinned ones not counted, and
      --  how many a lookup shows.
      Size         : Positive := 1_000;
      Shown        : Positive := 2;

      --  The most tokens the sleep runs of one day use, all harnesses
      --  together.
      Sleep_Tokens : Natural  := 300_000;

      --  After how many turns of a session the stand of its topic is written
      --  anew in the background. 0 never does. Only with a deep Sleep.
      Stand_Turns  : Natural  := 5;

      --  What happened in past sessions: off neither brings it up nor writes
      --  it.
      Experience            : Boolean  := True;

      --  The most experiences one session writes, and the most of all topics
      --  together. Where a topic stands is not counted.
      Experience_Episode    : Positive := 5;
      Experience_Size       : Positive := 100;

      --  Days until an experience is forgotten, and until a small thing or an
      --  open point that was closed is.
      Experience_Days       : Positive := 30;
      Experience_Small_Days : Positive := 7;

      --  The most open intentions of one topic, those without a topic counting
      --  together.
      Intention_Size : Positive := 10;

      --  The character of the agent: off neither loads it nor lets it change.
      Personality       : Boolean  := True;

      --  Which trait leaves a full personality.
      Personality_Evict : Eviction := Oldest;
   end record;

   --  Whether the brain writes the stand of a topic itself. Without it the
   --  stop hook asks the agent.
   function Writes_Stand (S : Settings) return Boolean is
     (S.Experience and then S.Sleep = Deep and then S.Stand_Turns > 0);

   --  The settings, each found through Conf_Files.Resolve. A value that does
   --  not fit its setting counts as the default. With Enabled False the
   --  switches of its parts are False too, and Sleep is Off.
   function Load (V : Conf_Files.Variables) return Settings;

end Synapse.Adapters.Brain_Settings;
