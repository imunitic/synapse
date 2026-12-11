with Interfaces.C;

package body Synapse.Pipeline.Process_Ids is

   function Getpid return Interfaces.C.int
   with Import, Convention => C, External_Name => "getpid";

   function Current return Positive
   is (Positive (Getpid));

end Synapse.Pipeline.Process_Ids;
