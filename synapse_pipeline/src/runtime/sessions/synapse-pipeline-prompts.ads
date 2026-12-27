with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Earlier_Tries;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.States;

--  The text a session is started with: who the agent is, what it is to do,
--  what the pipeline has handed it so far, and how to report. The same for
--  every harness.

package Synapse.Pipeline.Prompts is

   --  Who can answer the step's agent: a person at the terminal it runs in,
   --  a person reached through a question, or nobody.
   type Answer_Mode is (In_Terminal, By_Question, Nobody);

   --  What a prompt is made of. The role and the assignment are the author's
   --  words; the rest is added to every step: the line saying
   --  which step it is and who can answer it, what the run was
   --  started with, what the step before reported or, for a pipeline
   --  step's conversion session, how its child run ended, for a handler
   --  the failure it caught, what the earlier tries of the step asked and
   --  were answered or instructed, the step's last result and a person's
   --  instructions when the session continues the step, and how to report.
   type Part_Kind is
     (Role_Part, Assignment_Part, Protocol_Part, Input_Part, Child_Part,
      Failure_Part, Previous_Part, Earlier_Part, Continue_Part,
      Contract_Part);

   --  The name of a kind in the description of a prompt.
   function Name_Of (Kind : Part_Kind) return String is
     (case Kind is
        when Role_Part       => "role",
        when Assignment_Part => "assignment",
        when Protocol_Part   => "protocol",
        when Input_Part      => "input",
        when Child_Part      => "child",
        when Failure_Part    => "failure",
        when Previous_Part   => "previous",
        when Earlier_Part    => "earlier",
        when Continue_Part   => "continue",
        when Contract_Part   => "contract");

   --  One part of a prompt and its text.
   type Part is record
      Kind : Part_Kind;
      Text : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The parts of a prompt, in order.
   package Part_Vectors is new Ada.Containers.Vectors (Positive, Part);

   --  Role and Assignment may be empty. Pipeline and Step are the names of
   --  the pipeline and of the step; Initial_Input
   --  is what the run began with and Previous_Output what the step before this
   --  one reported, null for the first. Outcomes is what the step declares it
   --  may end with, null when it declares none: the words and what each means
   --  are then the ones the reply is to choose from. Answering says who can
   --  answer the agent. In_Terminal: a person in the terminal, so the agent
   --  is told to ask in plain text when it needs to and to give the reply
   --  only when it is done. By_Question: a person reached through a
   --  question, so the agent is told to answer {"question": "<text>"} in
   --  place of the reply when it needs one, and that the run then continues
   --  the conversation. Nobody: the agent is told to decide and carry on.
   --  The reply it is asked for is the same in all three.
   --  Declared_Input is the pipeline's `Input`
   --  declaration, null when it has none: the input is then written as it
   --  is, as JSON. With one, it is written as a list, one entry per declared
   --  field in declared order: `- <name>: <value>` and the field's
   --  description on the next line, indented by two spaces. A field the
   --  input does not give is `(not given)`; a string is written as it is, a
   --  list one item per line as `  - <item>` (an item with fields as compact
   --  JSON), and an integer or boolean as JSON.
   --  Data is the step's `Data` declaration, null when it has none. The
   --  contract then lists the fields to put in `data` after the outcome
   --  words, each as `- <name> (<type>, required|optional): <description>`
   --  (a list's item fields indented under it), and then, for each
   --  outcome in Outcomes that has `data`, "With <Word>, also put:" and its
   --  fields. Refused holds the problems with the step's previous answer,
   --  empty on a first attempt: the contract then starts by naming them.
   --  With no Data, no outcome `data` and nothing refused, the contract is
   --  the same as without them. The contract always ends by telling the
   --  agent to build its reply with `synapse-pipeline result` for Pipeline
   --  and Step, or to reply with the object directly when it cannot run
   --  commands.
   --  Instructions is what a person told the step to do after its last
   --  result, Last_Result, when the session continues the step; "" for an
   --  ordinary session, which has no continue part. With instructions, the
   --  continue part is a heading line, the `outcome:`, `summary:` and
   --  `data:` lines of Last_Result (data as compact JSON), a blank line and
   --  the instructions as they were typed.
   --  Child is the child run of a pipeline step, present for its conversion
   --  session only. With one there is no previous part: the child part takes
   --  its place. For a completed child it says which pipeline ran as which
   --  child run, gives the child's result as JSON on the next line and ends
   --  with a line pointing at `synapse-pipeline info <id>`. For a failed
   --  child it names the step it failed at (or that it failed before its
   --  first step), the failure's kind and message, and the same `info` line;
   --  a child that did not start has no id, so only its message is given.
   --  Caught is the failure a handler step caught, present only while the
   --  run is at the handler. With one, the failure part says
   --  `The step <step> failed in visit <n> with <kind>: <message>` and, when
   --  the failed step was a pipeline step whose child run failed, a second
   --  line `Its child run was <id>; read its record with synapse-pipeline
   --  info <id>.`; and the previous part, Previous_Output being the result
   --  the failed step was given, starts `The step <step> was given this
   --  result:` in place of `The step before yours reported this result:`.
   --  Earlier is what is known of the earlier tries of the same visit, and
   --  Execution_Id the run they are of. When one was interrupted, the earlier
   --  part says so and names the `synapse-pipeline changes` command that
   --  prints what they changed; it then gives each answered question with its
   --  answer, and the instructions given before the run was continued, each
   --  with who gave it when that was not the person. With none of them there
   --  is no earlier part.
   --  The parts of the prompt, in order, without the ones that are empty.
   function Parts
     (Role            : String;
      Assignment      : String;
      Pipeline        : String;
      Step            : String;
      Initial_Input   : Synapse.Core.JSON.Value;
      Previous_Output : Synapse.Core.JSON.Value;
      Outcomes        : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Answering       : Answer_Mode := Nobody;
      Declared_Input  : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Data            : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Refused         : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector;
      Instructions    : String := "";
      Last_Result     : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Child           : Sessions.Child_Report := (Present => False);
      Caught          : States.Caught_Failure := (Present => False);
      Earlier         : Earlier_Tries.Report := (others => <>);
      Execution_Id    : String := "")
      return Part_Vectors.Vector;

   --  What a step's agent is told when Text answers its question, or gives it
   --  instructions: Text as it is when the person gave it. When By gave it for
   --  the person, a line that says so and a blank line come first, so that the
   --  agent does not take it for the person's own word.
   function Answer_Text
     (Text : String; By : Synapse.Core.Optional_Text.Option) return String;

   --  The prompt the parts make: each followed by a blank line.
   function Text_Of (Parts : Part_Vectors.Vector) return String;

   --  The prompt: its parts, each followed by a blank line.
   function Build
     (Role            : String;
      Assignment      : String;
      Pipeline        : String;
      Step            : String;
      Initial_Input   : Synapse.Core.JSON.Value;
      Previous_Output : Synapse.Core.JSON.Value;
      Outcomes        : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Answering       : Answer_Mode := Nobody;
      Declared_Input  : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Data            : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Refused         : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector;
      Instructions    : String := "";
      Last_Result     : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Child           : Sessions.Child_Report := (Present => False);
      Caught          : States.Caught_Failure := (Present => False);
      Earlier         : Earlier_Tries.Report := (others => <>);
      Execution_Id    : String := "")
      return String;

end Synapse.Pipeline.Prompts;
