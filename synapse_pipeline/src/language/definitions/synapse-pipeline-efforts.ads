with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Harnesses;

--  How much effort a step's model is asked to put in, checked against the
--  harness that runs the step. Each harness declares what it takes, as one
--  type implementing `Rules`.

package Synapse.Pipeline.Efforts is

   --  What a harness takes as an effort.
   type Rules is interface;

   function Is_Offered (Item : Rules; Value : String) return Boolean
   is abstract;

   --  The efforts offered, as "low, medium, high", for messages. Empty when
   --  the names are variants that belong to the model.
   function Names (Item : Rules) return String is abstract;

   --  Value as it is passed to the harness.
   function Normalized (Item : Rules; Value : String) return String
   is abstract;

   --  Why an effort cannot be given without a model, as the end of a message;
   --  empty when it can.
   function Model_Need (Item : Rules) return String is abstract;

   --  The rules of a harness with a fixed list, compared without regard to
   --  case and passed on in lower case. An effort needs no model.
   type Listed is abstract new Rules with null record;

   --  The names offered, in lower case.
   function Offered (Item : Listed) return Synapse.Core.Text_Lists.Vector
   is abstract;

   overriding function Is_Offered
     (Item : Listed; Value : String) return Boolean;
   overriding function Names (Item : Listed) return String;
   overriding function Normalized
     (Item : Listed; Value : String) return String;
   overriding function Model_Need (Item : Listed) return String;

   --  The same, asked of the rules of Harness.
   function Is_Offered
     (Harness : Harnesses.Harness_Kind; Value : String) return Boolean;
   function Names (Harness : Harnesses.Harness_Kind) return String;
   function Normalized
     (Harness : Harnesses.Harness_Kind; Value : String) return String;
   function Model_Need (Harness : Harnesses.Harness_Kind) return String;

end Synapse.Pipeline.Efforts;
