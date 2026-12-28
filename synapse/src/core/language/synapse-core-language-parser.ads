with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Language.Lexer;
with Synapse.Core.Language.Source_Errors;

--  The second layer of the language of `.synapse` files: tokens to the one
--  definition a file holds. The parser knows no kinds of definition; a
--  Grammar names them and says what their bodies may hold:
--
--    file       = definition End_Of_Input
--    definition = Kind Name [ attributes ] "{" { statement } "}"  (with body)
--               | Kind Name attributes ";"                     (without body)
--    statement  = Name attributes ";"
--               | ItemKind Name [ attributes ] ";"
--                     (only when the kind lists item kinds, and then the
--                     only form; no chains)
--               | Name { "->" Name } [ attributes ] ";"
--                     (only when chains are allowed; one "->" or more)
--    attributes = "[" [ attribute { "," attribute } ] "]"
--    attribute  = Name "=>" ( Name | String | Integer | JSON value
--                           | patterns )
--    patterns   = list      (only where Lexer reads a "[" after "=>" as one)
--    list       = "[" [ term { "," term } ] "]"
--    term       = Variable | Name | String | Integer | list
--
--  The parser reads what is written and no more: whether an attribute is a
--  real one, or an item is declared once, is for the checks that follow. A
--  reserved name may name an attribute but not a definition or an item. What
--  the terms of a list of patterns mean is for those checks too; here lists
--  nest at most Max_List_Depth deep and that is all.

package Synapse.Core.Language.Parser is

   use type Lexer.Token_Kind;

   --  A list of names or keywords.
   package Text_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String,
      Ada.Strings.Unbounded."=");

   --  A kind of definition: the keyword that opens it, whether it has a
   --  body in braces or ends with `;` after its attributes, and the words
   --  that may open an item of its body. The close message calls the kind
   --  by its keyword in lower case. An item kind word is not reserved: it
   --  may also name an item.
   type Kind_Rule is record
      Keyword    : Ada.Strings.Unbounded.Unbounded_String;
      Has_Body   : Boolean := False;
      --  In the order "expected A, B or C" names them; empty: items are
      --  `Name [attributes];` as before.
      Item_Kinds : Text_Vectors.Vector;
   end record;

   --  The kinds of definition a grammar allows.
   package Kind_Rule_Vectors is new Ada.Containers.Vectors
     (Positive, Kind_Rule);

   --  What a language's definitions may hold.
   type Grammar is record
      --  In the order "expected A, B or C" names them.
      Kinds          : Kind_Rule_Vectors.Vector;
      --  What a body item is called in messages, such as "step".
      Item_Noun      : Ada.Strings.Unbounded.Unbounded_String;
      Allows_Chains  : Boolean := False;
      --  A name a chain may end at without it naming an item, such as
      --  "End"; empty for none. Nothing may follow it in a chain.
      Terminal       : Ada.Strings.Unbounded.Unbounded_String;
      --  The message when a chain goes on after Terminal.
      Terminal_Error : Ada.Strings.Unbounded.Unbounded_String;
      --  Names no definition or item may have.
      Reserved       : Text_Vectors.Vector;
   end record;

   --  A definition, or the first error.
   package Parse_Results is new Synapse.Core.Results
     (Definition, Source_Errors.Source_Error);

   --  Whether Tokens is not empty and its last token is End_Of_Input, as
   --  Lexer.Tokenize leaves every list. A function of its own, with its body
   --  in the body, because GNATprove 16.1.0 crashes on the container call when
   --  it is written in the precondition itself.
   function Ends_With_End_Of_Input
     (Tokens : Lexer.Token_Vectors.Vector) return Boolean;

   --  The definition in a token list that ends with End_Of_Input, or the
   --  first thing wrong with it and where.
   function Parse
     (Tokens : Lexer.Token_Vectors.Vector; Rules : Grammar)
      return Parse_Results.Result
   with Pre => Ends_With_End_Of_Input (Tokens);

   --  The definition in a text: Tokenize, then Parse.
   function Parse_Source
     (Source : String; Rules : Grammar) return Parse_Results.Result
   with Pre => Source'Last < Positive'Last;

   --  The terms of a list of patterns, or the first error.
   package Term_Results is new Synapse.Core.Results
     (Term_Vectors.Vector, Source_Errors.Source_Error);

   --  The one list of patterns in a text that holds nothing else.
   function Parse_Patterns (Source : String) return Term_Results.Result
   with Pre => Source'Last < Positive'Last;

end Synapse.Core.Language.Parser;
