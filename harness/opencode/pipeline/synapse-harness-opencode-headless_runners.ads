with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;

--  How OpenCode runs one non-interactive session of a pipeline step, and how
--  its output reads.
package Synapse.Harness.Opencode.Headless_Runners is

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

   --  The model reference OpenCode is given: Step's model, then "#" and its
   --  effort when it names one. Only called when Step names a model.
   function Model_Reference
     (Step : Synapse.Pipeline.Resolved.Step) return String;

   --  Adds `-m M#E`, as far as Step names them; an effort without a model
   --  adds nothing.
   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector;
      Step : Synapse.Pipeline.Resolved.Step);

   --  The configuration an OpenCode session of Step is given in
   --  OPENCODE_CONFIG_CONTENT: the permissions of its level and, when
   --  With_Model is set and the step names one, its model. Empty when there is
   --  nothing to set.
   function Config
     (Step : Synapse.Pipeline.Resolved.Step; With_Model : Boolean)
      return String;

end Synapse.Harness.Opencode.Headless_Runners;
