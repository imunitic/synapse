with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Efforts;

--  The efforts Claude Code takes.
package Synapse.Harness.Claude.Efforts is

   type Rules is new Synapse.Pipeline.Efforts.Listed with null record;

   overriding function Offered
     (Item : Rules) return Synapse.Core.Text_Lists.Vector;

end Synapse.Harness.Claude.Efforts;
