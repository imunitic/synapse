with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Core.Text_Lists;

--  The choice a step's `Pipeline` may be in place of a name: which pipeline
--  to run as the step's child, decided by conditions on the result the step
--  is given.
--
--  It is written as a JSON object, `{"cases": [{"when": rule, "pipeline":
--  "Name"}], "else": "Name"}`. The cases are tried in order, the first whose
--  `when` is true names the pipeline, and `else` does when none is. A `when`
--  is a JsonLogic rule as an edge's guard is. Nothing outside this package
--  looks into the JSON.

package Synapse.Pipeline.Choices is

   --  The JSON values a choice is written in.
   package JSON renames Synapse.Core.JSON;

   --  One case of a choice: the pipeline it names when its condition is true.
   type Choice_Case is record
      Condition : JSON.Value;  --  a JsonLogic rule, as an edge's guard
      Pipeline  : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The cases of a choice, in the order tried.
   package Case_Vectors is new Ada.Containers.Vectors (Positive, Choice_Case);

   --  The pipelines a step chooses from. Otherwise is the `else`; it is empty
   --  only for a step without a choice.
   type Choice is record
      Cases     : Case_Vectors.Vector;
      Otherwise : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Whether Item is a choice at all, and not the absence of one.
   function Is_Given (Item : Choice) return Boolean;

   --  What is wrong with Written as a choice, the first problem only.
   function Problem (Written : JSON.Value)
      return Synapse.Core.Optional_Text.Option;

   --  The choice Written stands for.
   function From_JSON (Written : JSON.Value) return Choice
   with Pre => not Problem (Written).Found;

   --  Item in the form it is written in.
   function To_JSON (Item : Choice) return JSON.Value;

   --  The pipelines Item names, each once, in the order written, else last.
   function Names_In (Item : Choice) return Synapse.Core.Text_Lists.Vector;

   --  How a child's pipeline was decided: the step names one, a case of its
   --  choice was true, or none was.
   type Pick_Source is (No_Choice, By_Case, By_Else);

   --  The pipeline picked and how.
   type Picked is record
      Pipeline : Ada.Strings.Unbounded.Unbounded_String;
      Source   : Pick_Source := No_Choice;
      Position : Natural := 0;  --  the case, from 1; 0 unless By_Case
   end record;

   --  A pick, or why a condition could not be evaluated.
   package Pick_Results is new Synapse.Core.Results
     (Picked, Ada.Strings.Unbounded.Unbounded_String);

   --  The pipeline to run for a step given Result, a document with outcome,
   --  summary and data as a guard sees it. A condition that cannot be
   --  evaluated, or does not come to true or false, is a failure that names
   --  its case; the cases after a true one are not looked at.
   function Pick (Item : Choice; Result : JSON.Value)
      return Pick_Results.Result
   with Pre => Is_Given (Item);

end Synapse.Pipeline.Choices;
