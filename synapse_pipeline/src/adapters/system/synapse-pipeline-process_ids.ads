--  The id of this program's process, which a desktop host uses to stop one
--  run (a child run among them) without stopping the others, and whether
--  another process is still there.

package Synapse.Pipeline.Process_Ids is

   --  The id the operating system gives this program's process.
   function Current return Positive;

   --  Whether a process with the id Pid is still there. A process this
   --  program may not look at counts as there.
   function Is_Alive (Pid : Positive) return Boolean;

end Synapse.Pipeline.Process_Ids;
