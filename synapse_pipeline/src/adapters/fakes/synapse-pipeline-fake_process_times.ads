with Ada.Containers.Vectors;

with Synapse.Pipeline.Process_Times;

--  Processes that a test says are there.

package Synapse.Pipeline.Fake_Process_Times is

   --  Scripted process lists, one for each call.
   package Sample_Vectors is new
     Ada.Containers.Vectors
       (Positive,
        Process_Times.Process_Vectors.Vector,
        Process_Times.Process_Vectors."=");

   --  A process reader with scripted answers.
   type Fake_Reader is limited new Process_Times.Reader with record
      --  Answered in order, whatever process is asked about; after the last
      --  one that is answered again. Without any there are no processes.
      Samples : Sample_Vectors.Vector;

      --  How often it was asked, and about which process last.
      Asked   : Natural := 0;
      Pid     : Natural := 0;
   end record;

   --  The next of the Samples, whatever Pid is.
   overriding
   function Below
     (R : in out Fake_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector;

end Synapse.Pipeline.Fake_Process_Times;
