with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;

--  How Codex runs one non-interactive session of a pipeline step, and how its
--  output reads.
package Synapse.Harness.Codex.Headless_Runners is

   type Runner is new Synapse.Pipeline.Harness_Commands.Headless
     with null record;

   overriding function Build
     (Item   : Runner;
      Step   : Synapse.Pipeline.Resolved.Step;
      Prompt : String;
      Mode   : Synapse.Pipeline.Harness_Commands.Session_Mode :=
        Synapse.Pipeline.Harness_Commands.Throwaway)
      return Synapse.Pipeline.Harness_Commands.Command_Results.Result;

   overriding function Resume
     (Item    : Runner;
      Step    : Synapse.Pipeline.Resolved.Step;
      Session : String;
      Answer  : String;
      May_Ask : Boolean)
      return Synapse.Pipeline.Harness_Commands.Command_Results.Result;

   overriding function Interpret
     (Item  : Runner;
      Ended : Synapse.Pipeline.Session_Process.Process_Outcome)
      return Synapse.Pipeline.Harness_Commands.Reply;

   --  The name of the sandbox Codex gives Step for the level of its
   --  permissions. A read-only step has the sandbox of a workspace-write one.
   function Sandbox (Step : Synapse.Pipeline.Resolved.Step) return String;

   --  Adds `-m M -c model_reasoning_effort="E"`, as far as Step names them.
   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector;
      Step : Synapse.Pipeline.Resolved.Step);

end Synapse.Harness.Codex.Headless_Runners;
