with Synapse.Ports.Variables;

--  The process environment. `HOME` falls back to `USERPROFILE`, so a lookup
--  relative to the home directory works on Windows too.

package Synapse.Adapters.System_Variables is

   --  The port these variables implement.
   package Port renames Synapse.Ports.Variables;

   --  The variables of the process environment.
   type System_Variables is limited new Port.Variables with null record;

   --  The value of the environment variable Name, or nothing.
   overriding
   function Get (V : System_Variables; Name : String) return Port.Maybe_Value;

end Synapse.Adapters.System_Variables;
