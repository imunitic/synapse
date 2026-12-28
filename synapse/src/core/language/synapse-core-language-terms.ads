with Synapse.Core.JSON;

--  The terms of a list of patterns as text and as JSON, the form in which
--  patterns travel inside the programs. All three functions work on a whole
--  list, the outer list first, as the parser leaves it; an empty vector is no
--  list and gives the empty text and null.

package Synapse.Core.Language.Terms with
  SPARK_Mode => Off
is

   --  The terms as they are written, on one line, strings in JSON escapes.
   function Image (Terms : Term_Vectors.Vector) return String;

   --  A list is an array, a text a string, a number a number, True and
   --  False booleans, a variable {"variable": "link"} and any other word
   --  {"name": "blocks"}.
   function To_JSON (Terms : Term_Vectors.Vector) return JSON.Value;

   --  The terms To_JSON wrote, each at line 1, column 1. An empty vector
   --  when Item is anything else.
   function From_JSON (Item : JSON.Value) return Term_Vectors.Vector;

end Synapse.Core.Language.Terms;
