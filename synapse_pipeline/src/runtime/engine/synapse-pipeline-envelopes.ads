with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;

--  What a step hands back: its result, in one fixed shape that a pipeline
--  checks before it acts on any of it.
--
--    {"outcome": "Approved", "summary": "what happened", "data": {...}}
--
--  `outcome` is a word the pipeline's guards can test and is never empty;
--  `summary` is for a person; `data` is an object whose fields the step's own
--  instructions describe. There is nothing else: a result with another member
--  is refused, so that a guard has exactly three things to read.
--
--  A step that may ask a person can hand back a question instead:
--
--    {"question": "Which branch?"}
--
--  one member, a non-empty string. A question is never a result: `Parse`
--  refuses it, and only `Question_Of` reads it, so a step that was not
--  offered the question form cannot ask. `Schema_With_Question` offers both
--  forms as one flat object, since a harness may refuse a schema that is a
--  choice at its top level; the checks, not the schema, tell them apart.

package Synapse.Pipeline.Envelopes is

   --  The JSON values results are read from and written as.
   package JSON renames Synapse.Core.JSON;

   --  A step's result.
   type Envelope is record
      Outcome : Ada.Strings.Unbounded.Unbounded_String;
      Summary : Ada.Strings.Unbounded.Unbounded_String;
      Data    : JSON.Value := JSON.Make_Object ([1 .. 0 => <>]);
   end record;

   --  The result as an object with `outcome`, `summary` and `data`.
   function To_JSON (Item : Envelope) return JSON.Value;

   --  The result as JSON text.
   function To_Text (Item : Envelope) return String;

   --  The envelope as a JSON Schema, for a harness that can be told what to
   --  answer with. It says what the checks below accept and nothing else.
   function Schema return JSON.Value;

   --  Schema, or the question form: what a step that may ask answers with.
   function Schema_With_Question return JSON.Value;

   --  The question Text asks, when it is one: an object whose only member
   --  is a non-empty string `question`. Nothing for anything else.
   function Question_Of
     (Text : String) return Synapse.Core.Optional_Text.Option
   with Pre => Text'Last < Positive'Last;

   --  What is wrong with a result, said by where in it.
   package Envelope_Results is new Synapse.Core.Results
     (Envelope, Ada.Strings.Unbounded.Unbounded_String);

   --  The envelope in Document, or what is wrong with it.
   function From_JSON
     (Document : JSON.Value) return Envelope_Results.Result;

   --  The envelope in a text that is exactly one JSON document.
   function Parse (Text : String) return Envelope_Results.Result
   with Pre => Text'Last < Positive'Last;

end Synapse.Pipeline.Envelopes;
