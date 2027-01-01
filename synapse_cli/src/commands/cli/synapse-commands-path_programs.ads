--  Programs as a command finds them.

package Synapse.Commands.Path_Programs is

   --  The program called Name on the PATH this command runs with, as the path
   --  to it, or "" when there is none.
   function Locate (Env : Environment; Name : String) return String;

   --  The folder this program runs from: its own path's, or when it was found
   --  on PATH by its name, the folder it was found in; "" when neither says.
   function Own_Directory (Env : Environment) return String;

end Synapse.Commands.Path_Programs;
