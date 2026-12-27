with Synapse.Pipeline.Process_Times;

--  Asks the operating system for the processes and their times. The body is
--  chosen per platform.

package Synapse.Pipeline.System_Process_Times is

   --  The operating system's process table.
   type System_Reader is limited new Process_Times.Reader with null record;

   --  The processes below Pid, with their processor times.
   overriding
   function Below
     (R : in out System_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector;

end Synapse.Pipeline.System_Process_Times;
