--  The largest values the language accepts for the settings that repeat a
--  paid agent session. A value above one is a mistake, so validation
--  refuses it, and the types below carry the bound to every later use.

package Synapse.Pipeline.Limits is

   --  The most retries a step may have, and the most times an edge may fire.
   Largest_Repeat : constant := 100;

   --  A count of retries or of the times an edge fires.
   subtype Repeat_Count is Natural range 0 .. Largest_Repeat;

   --  The most steps a pipeline may allow a run.
   Largest_Steps : constant := 10_000;

   --  A count of the steps of a run.
   subtype Step_Count is Natural range 0 .. Largest_Steps;

end Synapse.Pipeline.Limits;
