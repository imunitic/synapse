with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Core.Text_Lists;

--  The guards on a pipeline's edges: what a guard may see, whether a guard is
--  a rule that can be evaluated, and whether it holds of a step's result.
--
--  A guard is a rule over the finished step's result and nothing else:
--  `outcome`, `summary` and `data`, whatever else the result document holds.
--  As JSON it is an array, the patterns that Synapse.Core.Patterns writes, or
--  an object, a JsonLogic rule. Patterns hold when they fit; a JsonLogic rule
--  must come to a boolean. Any other answer, and any rule the evaluator
--  cannot run, is a failure to report and not an answer, so a guard that is
--  wrong never moves a pipeline.

package Synapse.Pipeline.Guards is

   --  The JSON values guards are written in.
   package JSON renames Synapse.Core.JSON;

   --  The result of a step as a guard sees it.
   function View
     (Outcome, Summary : String; Data : JSON.Value) return JSON.Value;

   --  What is wrong with Guard as a JsonLogic rule, found without running it:
   --  it must be a single rule, and every rule in it must name an operator
   --  the evaluator has. Nothing when it looks fine. Patterns are refused.
   function Problem (Guard : JSON.Value)
      return Synapse.Core.Optional_Text.Option;

   --  The data fields Guard reads: the first segment after `data.` of every
   --  `{"var": ...}` in it whose path is a literal string starting with
   --  `data.`, each named once, in the order first seen. A `var` given as a
   --  list reads its first element; a path that is not a literal string is
   --  skipped, since what it reads is not known until the guard runs. Of
   --  patterns, the properties they name.
   function Data_Fields_Read (Guard : JSON.Value)
      return Synapse.Core.Text_Lists.Vector;

   --  Whether a guard holds, or why it cannot be evaluated.
   package Guard_Results is new Synapse.Core.Results
     (Boolean, Ada.Strings.Unbounded.Unbounded_String);

   --  Whether Guard holds of Result, a document with `outcome`, `summary`
   --  and `data` members. Only those three are visible to the rule; a missing
   --  field reads as null, and fits no pattern.
   function Holds
     (Guard : JSON.Value; Result : JSON.Value) return Guard_Results.Result;

   --  Whether Guard is true whatever the result: no operator in it reads one
   --  (`var`, `missing` and `missing_some`), and it comes to true.
   function Always_True (Guard : JSON.Value) return Boolean;

end Synapse.Pipeline.Guards;
