with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Model_Lists;

--  OpenCode's models, named `provider/model` and printed by
--  `opencode models`.
package Synapse.Harness.Opencode.Model_Lists is

   type Lister is new Synapse.Pipeline.Model_Lists.Lister with null record;

   overriding function Claims (Item : Lister; Model : String) return Boolean;

   overriding function Arguments
     (Item : Lister) return Synapse.Core.Text_Lists.Vector;

end Synapse.Harness.Opencode.Model_Lists;
