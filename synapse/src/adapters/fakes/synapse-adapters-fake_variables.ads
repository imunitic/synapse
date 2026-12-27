with Ada.Containers.Indefinite_Ordered_Maps;

with Synapse.Ports.Variables;

--  A table of variables, for tests.

package Synapse.Adapters.Fake_Variables is

   --  The port this fake implements.
   package Port renames Synapse.Ports.Variables;

   --  Values by variable name.
   package Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);

   --  Variables read from Table.
   type Fake_Variables is limited new Port.Variables with record
      Table : Maps.Map;
   end record;

   --  The value of Name in the table, or nothing.
   overriding
   function Get (V : Fake_Variables; Name : String) return Port.Maybe_Value;

   --  Gives Name the value Value.
   procedure Set (V : in out Fake_Variables; Name, Value : String);

end Synapse.Adapters.Fake_Variables;
