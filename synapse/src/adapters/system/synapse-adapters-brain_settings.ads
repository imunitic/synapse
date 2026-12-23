with Synapse.Adapters.Conf_Files;

--  The settings of the brain, read together so that every part of it goes by
--  the same values.

package Synapse.Adapters.Brain_Settings is

   --  Which fragment leaves a full list.
   type Eviction is (Oldest, Random);

   type Settings is record
      --  The brain as a whole.
      Enabled      : Boolean  := True;

      --  Fragments and pointers with prompts and results.
      Lookup       : Boolean  := True;

      --  A pinned fragment stops a command once.
      Stop         : Boolean  := True;

      --  The daily run with a model.
      Sleep        : Boolean  := False;

      Evict        : Eviction := Oldest;

      --  How many fragments each list holds, and how many a lookup shows.
      Size         : Positive := 200;
      Shown        : Positive := 2;

      --  The most tokens the sleep runs of one day use, all harnesses
      --  together.
      Sleep_Tokens : Natural  := 300_000;
   end record;

   --  The settings, each found through Conf_Files.Resolve. A value that does
   --  not fit its setting counts as the default. With Enabled False the three
   --  parts are False too.
   function Load (V : Conf_Files.Variables) return Settings;

end Synapse.Adapters.Brain_Settings;
