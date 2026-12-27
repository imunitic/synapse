with Ada.Containers.Vectors;

--  How much processor time the programs use that a process has started: the
--  clue whether a command that says nothing still works. Implementations are
--  System_Process_Times and, for tests, Fake_Process_Times.

package Synapse.Pipeline.Process_Times is

   --  One running process.
   type Process_Info is record
      Pid    : Natural := 0;

      --  The process id of the one that started it.
      Parent : Natural := 0;

      --  The processor time it has used so far.
      Used   : Duration := 0.0;

      --  How long ago it was started, to a second or so.
      Age    : Duration := 0.0;
   end record;

   --  A list of processes.
   package Process_Vectors is new
     Ada.Containers.Vectors (Positive, Process_Info);

   --  The port that tells which processes are running.
   type Reader is limited interface;

   --  The processes below the process Pid: those it has started, those they
   --  have started, and so on, without Pid itself. Empty when there are none
   --  and when it cannot be told. Never raises.
   function Below
     (R : in out Reader; Pid : Positive) return Process_Vectors.Vector
   is abstract;

   --  The processes of Every that are below Pid.
   function Descendants
     (Every : Process_Vectors.Vector; Pid : Positive)
      return Process_Vectors.Vector;

end Synapse.Pipeline.Process_Times;
