with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Efforts;

--  The efforts Codex takes: the names its `ReasoningEffort` enum knows.
package Synapse.Harness.Codex.Efforts is

   type Rules is new Synapse.Pipeline.Efforts.Listed with null record;

   overriding function Offered
     (Item : Rules) return Synapse.Core.Text_Lists.Vector;

end Synapse.Harness.Codex.Efforts;
