with Synapse.Core.Text_Lists;
with Synapse.Ports.Process_Runner;

--  Runs programs through the operating system. The streams go through
--  temporary files, so a program that fills a pipe cannot deadlock the
--  caller whatever it does with its input and output.

package Synapse.Adapters.System_Process is

   --  The port this runner implements.
   package Port renames Synapse.Ports.Process_Runner;

   --  A runner that starts real processes.
   type System_Runner is limited new Port.Runner with null record;

   --  Runs Program with Args and waits for it, as the port describes.
   overriding
   function Run
     (R       : in out System_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Port.Options) return Port.Result;

end Synapse.Adapters.System_Process;
