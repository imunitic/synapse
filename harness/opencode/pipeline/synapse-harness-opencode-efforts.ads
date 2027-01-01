with Synapse.Pipeline.Efforts;

--  The effort OpenCode takes is a variant, which belongs to the model, so any
--  name of a variant's shape is taken, as written.
package Synapse.Harness.Opencode.Efforts is

   type Rules is new Synapse.Pipeline.Efforts.Rules with null record;

   overriding function Is_Offered
     (Item : Rules; Value : String) return Boolean;
   overriding function Names (Item : Rules) return String;
   overriding function Normalized
     (Item : Rules; Value : String) return String;
   overriding function Model_Need (Item : Rules) return String;

end Synapse.Harness.Opencode.Efforts;
