with Ada.Environment_Variables;

package body Synapse.Adapters.Child_Environment is

   procedure Set (Name, Value : String) is
   begin
      Ada.Environment_Variables.Set (Name, Value);
   end Set;

end Synapse.Adapters.Child_Environment;
