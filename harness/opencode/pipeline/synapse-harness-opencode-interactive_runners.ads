with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Resolved;

--  How OpenCode runs a pipeline step in a terminal, and how the export of its
--  session reads.
package Synapse.Harness.Opencode.Interactive_Runners is

   type Runner is new Synapse.Pipeline.Interactive_Harnesses.Interactive
     with null record;

   overriding function Build
     (Item    : Runner;
      Step    : Synapse.Pipeline.Resolved.Step;
      Prompt  : String;
      Session : Synapse.Pipeline.Interactive_Harnesses.Session_Handle)
      return Synapse.Pipeline.Harness_Commands.Command_Results.Result;

   overriding function Locate
     (Item    : Runner;
      Session : Synapse.Pipeline.Interactive_Harnesses.Session_Handle;
      Files   : Synapse.Pipeline.File_System.File_System'Class)
      return Synapse.Pipeline.Interactive_Harnesses.Transcript_Source;

   overriding function Resume
     (Item         : Runner;
      Step         : Synapse.Pipeline.Resolved.Step;
      Instructions : String;
      Session      : Synapse.Pipeline.Interactive_Harnesses.Session_Handle;
      Files        : Synapse.Pipeline.File_System.File_System'Class)
      return Synapse.Pipeline.Harness_Commands.Command_Results.Result;

   overriding function Reopen
     (Item    : Runner;
      Step    : Synapse.Pipeline.Resolved.Step;
      Session : Synapse.Pipeline.Interactive_Harnesses.Session_Handle)
      return Synapse.Pipeline.Harness_Commands.Command_Results.Result;

   overriding function Read_Turns
     (Item       : Runner;
      Transcript : String)
      return Synapse.Pipeline.Interactive_Harnesses.Turn_State;

end Synapse.Harness.Opencode.Interactive_Runners;
