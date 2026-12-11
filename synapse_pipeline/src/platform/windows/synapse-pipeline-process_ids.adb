with Synapse.Pipeline.Win32;

package body Synapse.Pipeline.Process_Ids is

   function Current return Positive
   is (Positive (Win32.Get_Current_Process_Id));

end Synapse.Pipeline.Process_Ids;
