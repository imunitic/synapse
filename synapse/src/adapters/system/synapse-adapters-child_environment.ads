--  The environment that the programs this one starts get.

package Synapse.Adapters.Child_Environment is

   --  Gives Name the value Value for every program started from now on, and
   --  for this one too. There is no way to set it for one program only,
   --  because Ports.Process_Runner passes on the environment as it is.
   procedure Set (Name, Value : String)
   with Pre => Name /= "";

end Synapse.Adapters.Child_Environment;
