with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Namespaces;
with Synapse.Pipeline.Syntax;

--  A pipeline and every definition it needs, as one JSON document that can be
--  handed to someone else.
--
--  A definition is kept as the text of its file, so comments and layout
--  survive. What a pipeline needs is found by following the names its
--  definitions write, not by merging steps with their systems: a system's
--  agent that a step overrides is never used, but validation asks for it all
--  the same, so it belongs in the export.

package Synapse.Pipeline.Exports is

   use Ada.Strings.Unbounded;

   Format : constant String := "synapse-pipeline-export/v1";

   --  One definition of an export.
   type Item is record
      Kind : Syntax.Definition_Kind;
      Name : Unbounded_String;

      --  The whole content of the definition's file.
      Text : Unbounded_String;
   end record;

   --  Definitions of an export, in order.
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  A pipeline with what it needs, as an export file holds it.
   type Export is record
      Pipeline    : Unbounded_String;
      Exported_By : Unbounded_String;

      --  The harnesses, in lower case, and the models that the definitions
      --  name, each in alphabetical order and once. A step that names no
      --  harness adds none, whatever the default harness here is.
      Harnesses   : Synapse.Core.Text_Lists.Vector;
      Models      : Synapse.Core.Text_Lists.Vector;

      --  Pipeline first, then the others by kind (pipeline, system, agent,
      --  prompt) and name.
      Definitions : Item_Vectors.Vector;
   end record;

   --  An export, or why there is none.
   package Export_Results is new Synapse.Core.Results
     (Export, Unbounded_String);

   --  The pipeline called Name with everything it reaches, or why a
   --  definition cannot be exported: its file can no longer be read, or is
   --  not valid UTF-8. Name is a pipeline of Defs that validation passed.
   function Collect
     (Files       : File_System.File_System'Class;
      Defs        : Namespaces.Namespace;
      Name        : String;
      Exported_By : String) return Export_Results.Result;

   --  The export as an indented JSON document that ends in a line feed. The
   --  same export always gives the same text.
   function To_Text (Item : Export) return String;

   --  The export that Text, the content of an export file, holds, or one
   --  sentence that says why it is refused. A definition of the result has a
   --  text that the parser accepts and that declares the definition's kind
   --  and name, so a name is never a path; no two names differ only in case,
   --  since they would be one file on macOS and Windows; and the pipeline is
   --  among the definitions. `exported_by`, `harnesses` and `models` may be
   --  missing and are then empty. Unknown members are ignored.
   function Parse (Text : String) return Export_Results.Result
   with Pre => Text'Last < Positive'Last;

end Synapse.Pipeline.Exports;
