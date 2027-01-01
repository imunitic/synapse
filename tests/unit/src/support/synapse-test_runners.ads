--  A process runner that runs nothing: it keeps the command line and gives
--  an answer of the test's choosing.

with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Ports.Process_Runner;

package Synapse.Test_Runners is

   use Ada.Strings.Unbounded;

   type Recording_Runner is limited new Synapse.Ports.Process_Runner.Runner
   with record
      --  The program and its arguments, of the last run.
      Ran     : Unbounded_String;
      Answer  : Synapse.Ports.Process_Runner.Result;
      --  Whether nothing can be started.
      Missing : Boolean := False;
   end record;

   overriding
   function Run
     (R       : in out Recording_Runner;
      Program : String;
      Args    : Synapse.Core.Text_Lists.Vector;
      Opts    : Synapse.Ports.Process_Runner.Options)
      return Synapse.Ports.Process_Runner.Result;

end Synapse.Test_Runners;
