package body Synapse.Test_Runners is

   overriding
   function Run
     (R       : in out Recording_Runner;
      Program : String;
      Args    : Synapse.Core.Text_Lists.Vector;
      Opts    : Synapse.Ports.Process_Runner.Options)
      return Synapse.Ports.Process_Runner.Result
   is
      pragma Unreferenced (Opts);
   begin
      if R.Missing then
         raise Synapse.Ports.Process_Runner.Process_Failure
           with "cannot run " & Program;
      end if;
      R.Ran := To_Unbounded_String (Program);
      for Arg of Args loop
         Append (R.Ran, " " & Arg);
      end loop;
      return R.Answer;
   end Run;

end Synapse.Test_Runners;
