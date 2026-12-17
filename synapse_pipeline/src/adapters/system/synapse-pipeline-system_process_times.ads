with Synapse.Pipeline.Process_Times;

--  Asks the operating system for the processes and their times. The body is
--  chosen per platform.

package Synapse.Pipeline.System_Process_Times is

   type System_Reader is limited new Process_Times.Reader with null record;

   overriding
   function Below
     (R : in out System_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector;

end Synapse.Pipeline.System_Process_Times;
