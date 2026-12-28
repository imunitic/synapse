with Ada.Containers.Vectors;

with Synapse.Core.Language;

--  What a definition file says, as the parser reads it and before anything
--  checks that it makes sense: the four kinds of definition, a pipeline's
--  steps and edges in the order they were written, and attribute lists whose
--  names are not yet known to be real. Every part carries the line and column
--  it came from, so that whatever is wrong with it later can be pointed at.

package Synapse.Pipeline.Syntax is

   --  A name, with where it was written: a step in an edge, the name of a
   --  definition, the name of an attribute. These generic parts are those of
   --  the language of `.synapse` files, renamed here so that every user of
   --  this package keeps its names.
   subtype Reference is Synapse.Core.Language.Reference;

   --  The right-hand side of `=>`.
   subtype Value_Kind is Synapse.Core.Language.Value_Kind;

   --  A value that is a name.
   function Name_Value return Value_Kind
     renames Synapse.Core.Language.Name_Value;

   --  A value that is a string.
   function String_Value return Value_Kind
     renames Synapse.Core.Language.String_Value;

   --  A value that is an integer.
   function Integer_Value return Value_Kind
     renames Synapse.Core.Language.Integer_Value;

   --  A value that is a JSON value.
   function JSON_Value return Value_Kind
     renames Synapse.Core.Language.JSON_Value;

   --  A value that is a list of patterns.
   function Pattern_Value return Value_Kind
     renames Synapse.Core.Language.Pattern_Value;

   --  An attribute's value: its kind, what it holds and where it is.
   subtype Value is Synapse.Core.Language.Value;

   --  References, in order.
   package Reference_Vectors renames Synapse.Core.Language.Reference_Vectors;

   --  `Name => value`, with where it was written.
   subtype Attribute is Synapse.Core.Language.Attribute;

   --  The attributes of one list, in the order written.
   package Attribute_Vectors renames Synapse.Core.Language.Attribute_Vectors;

   --  `Name [attributes];` inside a pipeline.
   type Step is record
      Name       : Reference;
      Attributes : Attribute_Vectors.Vector;
   end record;

   --  The steps of a pipeline, in the order written.
   package Step_Vectors is new Ada.Containers.Vectors (Positive, Step);

   --  `From -> To [attributes];`. A chain `A -> B -> C` is read as the edges
   --  A to B and B to C, each with the chain's attributes.
   type Edge is record
      From       : Reference;
      To         : Reference;
      Attributes : Attribute_Vectors.Vector;
   end record;

   --  The edges of a pipeline, in the order written.
   package Edge_Vectors is new Ada.Containers.Vectors (Positive, Edge);

   --  Which of the four keywords opens a definition.
   type Definition_Kind is
     (Pipeline_Definition, System_Definition, Agent_Definition,
      Prompt_Definition);

   --  The one definition a file holds. Every kind has an attribute list; a
   --  pipeline's is written before its body and may be left out, so it may
   --  be empty.
   type Definition (Kind : Definition_Kind := Pipeline_Definition) is record
      Name       : Reference;
      Attributes : Attribute_Vectors.Vector;

      case Kind is
         when Pipeline_Definition =>
            Steps : Step_Vectors.Vector;
            Edges : Edge_Vectors.Vector;

         when System_Definition | Agent_Definition | Prompt_Definition =>
            null;
      end case;
   end record;

   --  The keyword that opens a definition of this kind.
   function Keyword (Kind : Definition_Kind) return String is
     (case Kind is
        when Pipeline_Definition => "Pipeline",
        when System_Definition   => "System",
        when Agent_Definition    => "Agent",
        when Prompt_Definition   => "Prompt");

   --  The kind as a message or a JSON document says it: `pipeline`,
   --  `system`, `agent` or `prompt`.
   function Kind_Word (Kind : Definition_Kind) return String is
     (case Kind is
        when Pipeline_Definition => "pipeline",
        when System_Definition   => "system",
        when Agent_Definition    => "agent",
        when Prompt_Definition   => "prompt");

   --  Where an edge leads to end the run. It is not a step: an edge to it
   --  completes the run, and nothing can leave it.
   End_Name : constant String := "End";

   --  The value of On_Fail that hands a failed child run to the step's own
   --  session. It is not a step, so no step may be called that either.
   Continue_Name : constant String := "Continue";

   --  Whether a name is one of the keywords, the end of a run, or Continue,
   --  which no step may be called.
   function Is_Reserved (Name : String) return Boolean is
     (Name in "Pipeline" | "System" | "Agent" | "Prompt" | End_Name
              | Continue_Name);

end Synapse.Pipeline.Syntax;
