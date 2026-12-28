with Synapse.Core.Options;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;

--  What a note schema's rules go through when the schema is loaded: the
--  conversion from the word aliases a YAML key can hold to the symbols the
--  JsonLogic evaluator knows, and scans for the vocabulary files and
--  precomputed fields a schema's rules use.
--
--  A schema's `checks:` and `lints:` entries are written with `eq`, `lte`,
--  `not` and so on, because `==` and `<=` cannot be YAML keys. An entry whose
--  rule key is `fails_when` holds a list of patterns instead, the JSON form of
--  Synapse.Core.Patterns, which is never converted.
package Synapse.Core.Schema_Rules is

   --  The JSON values rules are given as.
   package JSON renames Synapse.Core.JSON;

   --  A list of vocabulary stems.
   type String_Array is
     array (Positive range <>) of Ada.Strings.Unbounded.Unbounded_String;

   --  Not Ok: the rule contains a bare `null`, which is only meaningful in a
   --  schema override document, where it deletes a key.
   package Rule_Options is new Synapse.Core.Options (JSON.Value);

   --  A converted rule, or none.
   subtype Rule_Result is Rule_Options.Option;

   --  The tree the evaluator takes. An object with exactly one key has that
   --  key renamed when it is a word alias (eq, ne, lt, lte, gt, gte, not); an
   --  object with several keys is data and keeps its keys. Scalars and arrays
   --  pass through, with their elements converted.
   function To_Rule (Value : JSON.Value) return Rule_Result;

   --  Each distinct `<stem>` of a `{"var": "vocabularies.<stem>"}` in Rule, in
   --  the order first seen. Only a one-key object is a `var` call.
   function Vocabulary_Stems (Rule : JSON.Value) return String_Array;

   --  Whether `{"var": Path}` occurs anywhere in Rule, as an exact match.
   function References_Var (Rule : JSON.Value; Path : String) return Boolean;

   --  Whether some `{"var": P}` in Rule has P equal to Prefix or starting
   --  with Prefix and a dot, so `body.blocks` matches `body.blocks.1` but
   --  not `body.blockset`.
   function References_Var_Prefix
     (Rule : JSON.Value; Prefix : String) return Boolean;

   --  The shape of one `checks:` or `lints:` entry: exactly one key that
   --  defines the rule (any operator name) besides the optional `message`,
   --  `severity`, `name`, `on`, `when`, `for_each` and `where`.
   type Entry_Shape (Is_Rule : Boolean := False) is record
      case Is_Rule is
         when True =>
            Key             : Ada.Strings.Unbounded.Unbounded_String;
            Rule            : JSON.Value;
            Message_Present : Boolean;
            --  `message` was there but is not a string.
            Message_Invalid : Boolean;

         when False =>
            null;
      end case;
   end record;

   --  Not Is_Rule when Entry is not a mapping, or has no rule key, or more
   --  than one.
   function Shape_Of (Entry_Value : JSON.Value) return Entry_Shape;

   --  The rule key of an entry whose rule is a list of patterns.
   Patterns_Key : constant String := "fails_when";

   --  Whether the entry's rule is a list of patterns and not JsonLogic.
   function Has_Patterns (Shape : Entry_Shape) return Boolean
   is (Shape.Is_Rule
       and then Ada.Strings.Unbounded.To_String (Shape.Key) = Patterns_Key);

   --  The entry's rule key and value as the one-key object To_Rule converts.
   function Rule_Object (Shape : Entry_Shape) return JSON.Value
   with Pre => Shape.Is_Rule;

   --  The vocabulary stems referenced by a schema's `checks:` and `lints:`,
   --  so a caller reads only the vocabulary files the schema uses. Patterns
   --  name none.
   function Needed_Vocabulary_Stems (Schema : JSON.Value) return String_Array;

   --  Whether a `checks:` entry references `id_is_unique`, so a caller can
   --  skip a vault-wide identity scan for a schema that never asks. Patterns
   --  never do.
   function Needs_Identity_Scan (Schema : JSON.Value) return Boolean;

   --  Whether a `checks:` or `lints:` entry reads `body.blocks` or
   --  `body.sections`: its rule, `when` or `where` references either by
   --  References_Var_Prefix, its `for_each` is one of them, or its patterns
   --  read a section or a block. A caller
   --  builds the blocks of a note only for such a schema.
   function Needs_Blocks (Schema : JSON.Value) return Boolean;

end Synapse.Core.Schema_Rules;
