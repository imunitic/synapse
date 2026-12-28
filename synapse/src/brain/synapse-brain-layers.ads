with Synapse.Adapters.Brain_Settings;

--  The layers of the brain. A layer is a kind of memory, and what is written
--  here says how it is forgotten and when it comes up; the base and the
--  lookups go by it.

package Synapse.Brain.Layers is

   --  By the order of use, by time, or when what it is about is done.
   type Forgetting is (By_Use, By_Time, When_Done);

   --  When something of a layer comes up.
   type Recall is (On_Waking, By_Cue, By_Event, When_Asked);

   --  A set of the moments at which something comes up.
   type Recalls is array (Recall) of Boolean;

   --  How one layer behaves.
   type Layer is record
      Forgets  : Forgetting;
      Comes_Up : Recalls;

      --  How many it holds.
      Limit : Positive;
   end record;

   --  In the order in which they come up.
   type Layer_Kind is (Facts, Experience, Intentions);

   Usual : constant Adapters.Brain_Settings.Settings := (others => <>);

   --  Only Limit depends on S.
   function Described
     (K : Layer_Kind; S : Adapters.Brain_Settings.Settings := Usual)
      return Layer is
     (case K is
         when Facts =>
           (Forgets  => By_Use,
            --  At the start of an episode only the pinned ones.
            Comes_Up =>
              [On_Waking | By_Cue | When_Asked => True,
               By_Event                        => False],
            Limit    => S.Size),
         when Experience =>
           (Forgets  => By_Time,
            --  At the start of an episode only where things stand.
            Comes_Up =>
              [On_Waking | By_Cue | When_Asked => True,
               By_Event                        => False],
            Limit    => S.Experience_Size),
         when Intentions =>
           (Forgets  => When_Done,
            Comes_Up =>
              [On_Waking | By_Cue | By_Event | When_Asked => True],
            --  Of each topic.
            Limit    => S.Intention_Size));

end Synapse.Brain.Layers;
