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

   --  The right-hand side of `=>`.
   type Value_Kind is
     (Name_Value, String_Value, Integer_Value, JSON_Value);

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
      end case;
   end record;

   package Reference_Vectors is new Ada.Containers.Vectors
     (Positive, Reference);

   type Attribute is record
      Name : Reference;
      Item : Value;
   end record;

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

   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  `A -> B -> C [attributes];` inside a body, where the grammar allows
   --  chains: the names in the order written, two or more, and the chain's
   --  attributes, which may be left out.
   type Chain is record
      Names      : Reference_Vectors.Vector;
      Attributes : Attribute_Vectors.Vector;
   end record;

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
