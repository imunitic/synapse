with Synapse.Core.Results;
--  The strict YAML reader note schema documents were written in, kept for
--  tests that write a schema document in YAML. Synapse itself reads schemas
--  in the language of `.synapse` files (Synapse.Core.Schema_Language).
--
--  It is not a general YAML reader. It accepts maps, lists, strings, decimal
--  integers, booleans, a literal `null`, flow lists of scalars (`[a, b]`) and
--  comments, with two-space indentation, and refuses what makes YAML
--  surprising: anchors and aliases, tags, block scalars, flow maps, more than
--  one document, tabs, implicit types such as `yes`, and duplicate keys.
--
--  A document reads as a JSON value: a map is an object (members in source
--  order), a list an array, `null` a JSON null.

with Synapse.Core.JSON;

package Synapse.Test_Schema_YAML with
  SPARK_Mode => Off
is

   package JSON renames Synapse.Core.JSON;

   --  Nesting limit of maps and lists.
   Max_Depth : constant := 128;

   type Fault is
     (Empty_Document, Tab_Indent, Invalid_Indent, Unexpected_Indent,
      Mixed_Collection, Malformed_Mapping, Duplicate_Key, Empty_Value,
      Anchor_Or_Alias, Custom_Tag, Block_Scalar, Flow_Map, Multiple_Documents,
      Implicit_Type, Unterminated_String, Invalid_Escape, Invalid_Integer,
      Invalid_Flow_List, Invalid_UTF8, Too_Deep);

   subtype Parse_Fault is Fault range Empty_Document .. Too_Deep;

   type Parse_Failure is record
      Fault : Parse_Fault;
      Line  : Natural;  --  1-based source line; 0 when none applies
   end record;

   package Parse_Results is new Synapse.Core.Results
     (JSON.Value, Parse_Failure);

   subtype Parse_Result is Parse_Results.Result;

   function Parse (Source : String) return Parse_Result with
     Pre => Source'Last < Positive'Last;

end Synapse.Test_Schema_YAML;
