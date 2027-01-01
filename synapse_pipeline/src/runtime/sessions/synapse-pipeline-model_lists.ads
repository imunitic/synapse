with Synapse.Core.Text_Lists;

--  A harness whose program can say which models it has.

package Synapse.Pipeline.Model_Lists is

   type Lister is interface;

   --  Whether Model is the name of one of this harness's models.
   function Claims (Item : Lister; Model : String) return Boolean is abstract;

   --  The arguments that make the program print its models, one a line.
   function Arguments (Item : Lister) return Synapse.Core.Text_Lists.Vector
   is abstract;

end Synapse.Pipeline.Model_Lists;
