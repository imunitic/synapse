with Synapse.Core.Results;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Namespaces;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.Source_Errors;

--  A pipeline definition and the systems, agents and prompts it names, made
--  into the one thing a run works from.
--
--  A step is merged with its system:
--    * each of Harness, Model, Effort, Permissions, Timeout, Idle_Timeout,
--      Command_Timeout, Retries, Outcomes and Agent is the step's own when it
--      has one, else the system's;
--    * the assignment is the step's `Prompt` when it has one, and then the
--      system's is dropped whole; otherwise it is the system's;
--    * the role is the `Prompt` of the agent that results.
--  A `Prompt` is text: written in place as a string, or the `Prompt` text of
--  the Prompt definition it names. Each Prompt definition a step uses is one
--  of its origins, listed once.
--  A step with no harness of its own or from its system takes the default
--  one. A chosen Selection replaces that: every step gets the selection's
--  harness, model and effort, empty where the selection has none, whatever
--  the step or its system declares.
--  The guard of a bare name such as `Changes_Requested` becomes the JsonLogic
--  test `outcome == "Changes_Requested"`; a guard written as JSON is kept as
--  it is, and patterns become the JSON array that stands for them.
--
--  This is for a pipeline that validation passed. Anything missing that it
--  would have caught is reported as a failure, not raised.

package Synapse.Pipeline.Resolution is

   --  The resolved pipeline, or why it cannot be resolved.
   package Resolve_Results is new Synapse.Core.Results
     (Resolved.Pipeline, Source_Errors.Source_Error);

   --  The pipeline called Name of Defs, resolved.
   function Resolve
     (Defs            : Namespaces.Namespace;
      Name            : String;
      Default_Harness : Harnesses.Kind_Options.Option;
      Selection       : Selections.Selection)
      return Resolve_Results.Result;

end Synapse.Pipeline.Resolution;
