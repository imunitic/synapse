with Synapse.Pipeline.Source_Errors;
with Synapse.Pipeline.Syntax;

--  What each attribute may be: where it may appear and what it may hold. An
--  attribute is checked on its own here; that two of them do not contradict,
--  or that a name they hold refers to something, is checked where the whole
--  definition is.
--
--    Agent            step, system   a name
--    System           step           a name
--    Prompt           step, system, agent   a string, not empty, or the
--                                           name of a Prompt definition
--                     prompt         a string, not empty
--    Description      pipeline, system, agent, prompt   a string
--    Harness          step, system   a name
--    Model            step, system   a name or a string
--    Effort           step, system   a name or a string, not empty
--    Permissions      step, system   a name
--    Timeout          step, system   a string such as "30m", at most 30 days
--    Idle_Timeout     step, system   the same
--    Command_Timeout  step, system   the same
--    Retries          step, system   an integer, at most 100
--    Pipeline         step           a name, or a JSON object of cases, see
--                                    Choices
--    On_Fail          step, pipeline  a step name, or Continue on a step
--    Outcomes         step, system   a JSON object from each outcome to its
--                                    meaning, see Outcomes
--    Input            pipeline       a JSON object declaring the input's
--                                    fields, see Synapse.Core.Object_Schema;
--                                    every problem with it is one error
--    Data             pipeline       a JSON object declaring fields, in the
--                                    shape of Input, without checks: the
--                                    shapes its steps' data may name
--                     step, system   a JSON object declaring the fields a
--                                    step puts in data, in the shape of
--                                    Input, or a list of the names the
--                                    pipeline declares, see Data_Shapes;
--                                    every problem is one error
--    Max_Steps        pipeline       an integer, from 1 to 10000
--    When             edge           a name, a JSON value or a list of
--                                    patterns about the result, see Guards;
--                                    a problem with a pattern is at its own
--                                    place
--    Max_Iterations   edge           an integer, from 1 to 100
--    While_Decreasing  edge          a name, of a data field of the step
--    Max_Extensions   edge           an integer, from 1 to 100
--    Ask              edge           the name True

package Synapse.Pipeline.Attributes is

   --  The kind of place an attribute is written in.
   type Context is
     (Step_Context, Edge_Context, System_Context, Agent_Context,
      Pipeline_Context, Prompt_Context);

   --  An error or none.
   package Error_Options renames Source_Errors.Error_Options;

   --  What is wrong with Item as an attribute of a Where, or nothing. The
   --  error is at the attribute's name when the attribute does not belong
   --  there, and at its value, or the pattern in it, when that is wrong.
   function Check
     (Where : Context; Item : Syntax.Attribute) return Error_Options.Option;

   --  Whether Name is one of the attributes there are.
   function Is_Known (Name : String) return Boolean;

end Synapse.Pipeline.Attributes;
