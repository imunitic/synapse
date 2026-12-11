--  The id of this program's process, which a desktop host uses to stop one
--  run (a child run among them) without stopping the others.

package Synapse.Pipeline.Process_Ids is

   --  The id the operating system gives this program's process.
   function Current return Positive;

end Synapse.Pipeline.Process_Ids;
