with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;

--  The language of `.synapse` files: its lexer, its source errors, its
--  generic parser and what that parser reads. Pipelines and vault views are
--  both written in it.
--
--  The types here are what a file says before anything checks that it makes
--  sense: one definition with its kind as written, its name, its attribute
--  list and, for a kind with a body, the items and chains of that body in the
--  order they were written. Every part carries the line and column it came
--  from, so that whatever is wrong with it later can be pointed at.

package Synapse.Core.Language is

   --  A name, with where it was written: an item, the name of a definition,
   --  the name of an attribute.
   type Reference is record
      Name   : Ada.Strings.Unbounded.Unbounded_String;
      Line   : Positive := 1;
      Column : Positive := 1;
   end record;

   --  What a term of a list of patterns is.
   type Term_Kind is
     (Variable_Term, Word_Term, Text_Term, Number_Term, List_Term);

   --  One term of a list of patterns. Text is a variable's name without the
   --  colon, a word, or a text. A list's items follow it directly; Last is the
   --  index of the last term inside the list, and the term's own index for any
   --  other kind and for an empty list.
   type Term is record
      Kind   : Term_Kind := Word_Term;
      Line   : Positive := 1;
      Column : Positive := 1;
      Text   : Ada.Strings.Unbounded.Unbounded_String;
      Number : Long_Long_Integer := 0;
      Last   : Positive := 1;
   end record;

   --  The terms of a list of patterns, the outer list first.
   package Term_Vectors is new Ada.Containers.Vectors (Positive, Term);

   --  How deep the lists of a list of patterns may nest, the outer one
   --  counted.
   Max_List_Depth : constant := 32;

   --  The right-hand side of `=>`.
   type Value_Kind is
     (Name_Value, String_Value, Integer_Value, JSON_Value, Pattern_Value);

   --  The value of an attribute, by how it was written.
   type Value (Kind : Value_Kind := Name_Value) is record
      Line   : Positive := 1;
      Column : Positive := 1;

      case Kind is
         when Name_Value =>
            Name : Ada.Strings.Unbounded.Unbounded_String;

         when String_Value =>
            Text : Ada.Strings.Unbounded.Unbounded_String;

         when Integer_Value =>
            Number : Long_Long_Integer := 0;

         when JSON_Value =>
            Source : Ada.Strings.Unbounded.Unbounded_String;
            Json   : Synapse.Core.JSON.Value;

         when Pattern_Value =>
            --  A list of patterns, the outer list first.
            Terms : Term_Vectors.Vector;
      end case;
   end record;

   --  Names in the order written.
   package Reference_Vectors is new Ada.Containers.Vectors
     (Positive, Reference);

   --  `Name => value`.
   type Attribute is record
      Name : Reference;
      Item : Value;
   end record;

   --  Attributes in the order written.
   package Attribute_Vectors is new Ada.Containers.Vectors
     (Positive, Attribute);

   --  `Name [attributes];` inside a body, or `Kind Name [attributes];` and
   --  `Kind Name;` where the definition's kind lists item kinds. Kind is the
   --  item kind as written, with an empty Name when the definition's kind
   --  lists none.
   type Item is record
      Kind       : Reference;
      Name       : Reference;
      Attributes : Attribute_Vectors.Vector;
   end record;

   --  Items of a body in the order written.
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  `A -> B -> C [attributes];` inside a body, where the grammar allows
   --  chains: the names in the order written, two or more, and the chain's
   --  attributes, which may be left out.
   type Chain is record
      Names      : Reference_Vectors.Vector;
      Attributes : Attribute_Vectors.Vector;
   end record;

   --  Chains of a body in the order written.
   package Chain_Vectors is new Ada.Containers.Vectors (Positive, Chain);

   --  The one definition a file holds. A kind with a body may leave its
   --  attribute list out, so it may be empty; a kind without one has no
   --  items and no chains.
   type Definition is record
      Keyword    : Reference;
      Name       : Reference;
      Attributes : Attribute_Vectors.Vector;
      Items      : Item_Vectors.Vector;
      Chains     : Chain_Vectors.Vector;
   end record;

end Synapse.Core.Language;
