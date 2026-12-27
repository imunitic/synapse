with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Language.Source_Errors;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Core.Text_Lists;

--  Rules written as lists of patterns: "the note has a block of this kind",
--  "that block has more than one line". All patterns of a rule have to fit,
--  and the same variable in two places is the same thing:
--
--    rule    = "[" pattern { "," pattern } "]"
--    pattern = "[" thing "," name "," value "]"
--            | "[" operator "," value "," value "]"
--            | "[" "not" "," pattern { "," pattern } "]"
--
--  A thing is a variable, or a text that is the heading path of a section.
--  A name without quotes is one of Names; one in quotes is a property of the
--  note or a field of the result's data. The value in the last place may be
--  a list, which means one of these.
--
--  Every rule starts at `:note` or `:result`. A variable gets its value in
--  the last place of a pattern and can stand in a first place only below it,
--  so a rule is read from top to bottom.
--
--  A rule is worked out over the data tree of a note or over the result of a
--  step, in the same order, and for each item of a list again. What the data
--  does not have, and a null, fits nothing.

package Synapse.Core.Patterns with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;

   --  The errors Read reports.
   package Source_Errors renames Synapse.Core.Language.Source_Errors;

   --  What a rule starts at: `:note` in a schema and a view, `:result` on an
   --  edge of a pipeline.
   type Rule_Kind is (Note_Rule, Result_Rule);

   --  What a pattern can be about.
   type Thing is (A_Note, A_Section, A_Block, A_Result);

   --  A section is held as its heading path, so its value is a text that can
   --  also stand in a first place.
   type Value_Type is
     (Text_Value, Number_Value, Flag_Value, Section_Value, Block_Value);

   --  One name without quotes: what has it and what it gives.
   type Name_Row is record
      Of_Thing : Thing;
      Name     : Unbounded_String;
      Gives    : Value_Type;
      --  Whether the name stands for a list and fits once for each item.
      Many     : Boolean;
   end record;

   --  A table of names.
   type Name_Table is array (Positive range <>) of Name_Row;

   --  A table entry's text as an unbounded string.
   function "+" (Text : String) return Unbounded_String
     renames To_Unbounded_String;

   --  The names without quotes. A test of the desktop app reads this table
   --  and Operators from this file, so each row stays on one line.
   Names : constant Name_Table :=
     [(A_Note, +"path", Text_Value, Many => False),
      (A_Note, +"folder", Text_Value, Many => False),
      (A_Note, +"file_name", Text_Value, Many => False),
      (A_Note, +"content", Text_Value, Many => False),
      (A_Note, +"created_epoch", Number_Value, Many => False),
      (A_Note, +"updated_epoch", Number_Value, Many => False),
      (A_Note, +"sections", Section_Value, Many => True),
      (A_Note, +"blocks", Block_Value, Many => True),
      (A_Section, +"text", Text_Value, Many => False),
      (A_Section, +"words", Number_Value, Many => False),
      (A_Section, +"line", Number_Value, Many => False),
      (A_Section, +"links", Text_Value, Many => True),
      (A_Block, +"kind", Text_Value, Many => False),
      (A_Block, +"text", Text_Value, Many => False),
      (A_Block, +"words", Number_Value, Many => False),
      (A_Block, +"line", Number_Value, Many => False),
      (A_Block, +"lines", Number_Value, Many => False),
      (A_Block, +"section", Section_Value, Many => False),
      (A_Block, +"links", Text_Value, Many => True),
      (A_Block, +"depth", Number_Value, Many => False),
      (A_Block, +"checked", Flag_Value, Many => False),
      (A_Result, +"outcome", Text_Value, Many => False),
      (A_Result, +"summary", Text_Value, Many => False)];

   --  The operators a pattern can use.
   type Operator is
     (Is_Equal, Is_Not_Equal, Is_Less, Is_Less_Or_Equal, Is_Greater,
      Is_Greater_Or_Equal, Has_Text, Has_Prefix, Fits_Regex, Fits_Glob,
      Has_No_Fit);

   --  An operator and how it is written.
   type Operator_Row is record
      Op   : Operator;
      Name : Unbounded_String;
   end record;

   --  A table of operators.
   type Operator_Table is array (Positive range <>) of Operator_Row;

   Operators : constant Operator_Table :=
     [(Is_Equal, +"eq"),
      (Is_Not_Equal, +"ne"),
      (Is_Less, +"lt"),
      (Is_Less_Or_Equal, +"lte"),
      (Is_Greater, +"gt"),
      (Is_Greater_Or_Equal, +"gte"),
      (Has_Text, +"contains"),
      (Has_Prefix, +"starts_with"),
      (Fits_Regex, +"matches"),
      (Fits_Glob, +"glob"),
      (Has_No_Fit, +"not")];

   --  A variable, by its name without the colon, or a fixed value: a text, a
   --  number, a flag or, in a last place, an array of these.
   type Operand is record
      Is_Variable : Boolean := False;
      Variable    : Unbounded_String;
      Fixed       : JSON.Value;
   end record;

   --  The form of a pattern.
   type Pattern_Kind is
     (Name_Pattern, Property_Pattern, Operator_Pattern, Not_Pattern);

   --  One pattern. A name or a property has its thing in First, and Of_Thing
   --  says what that is; an operator has its two values in First and Second.
   --  The patterns inside a not follow it directly; Last is the index of the
   --  last one, and the pattern's own index for any other kind. Line and
   --  Column are where the name or the operator is written.
   type Pattern is record
      Kind     : Pattern_Kind := Not_Pattern;
      Line     : Positive := 1;
      Column   : Positive := 1;
      Of_Thing : Thing := A_Note;
      Name     : Unbounded_String;
      Op       : Operator := Has_No_Fit;
      First    : Operand;
      Second   : Operand;
      Last     : Positive := 1;
   end record;

   --  The patterns of a rule, a not's own right after it.
   package Pattern_Vectors is new Ada.Containers.Vectors (Positive, Pattern);

   --  A rule that Read has checked. Variables are the ones with a value at
   --  the end of the rule, Inside_Not the ones a not gave a value. The parts
   --  are visible because Rule_Results needs the whole type; only this
   --  package makes and reads them.
   type Rule is record
      Terms      : Language.Term_Vectors.Vector;
      Patterns   : Pattern_Vectors.Vector;
      Variables  : Text_Lists.Vector;
      Inside_Not : Text_Lists.Vector;
   end record;

   --  A rule, or the first error.
   package Rule_Results is new Synapse.Core.Results
     (Rule, Source_Errors.Source_Error);

   --  The rule Terms say, or the first thing wrong with it and where.
   function Read
     (Terms : Language.Term_Vectors.Vector; Kind : Rule_Kind)
      return Rule_Results.Result;

   --  Read on Language.Terms.From_JSON (Item).
   function From_JSON
     (Item : JSON.Value; Kind : Rule_Kind) return Rule_Results.Result;

   --  The rule in the JSON form From_JSON reads.
   function To_JSON (Item : Rule) return JSON.Value;

   --  The rule as it is written, on one line.
   function Image (Item : Rule) return String;

   --  Every property in quotes, each once, in the order first seen.
   function Properties (Item : Rule) return Text_Lists.Vector;

   --  The first property that Declared does not hold, at its place:
   --  "the schema has no field 'x'".
   function Undeclared
     (Item : Rule; Declared : Text_Lists.Vector)
      return Source_Errors.Error_Options.Option;

   --  Whether a pattern reads a section or a block.
   function Reads_Body (Item : Rule) return Boolean;

   --  What is wrong with the variables of Message, or none: a :name that is
   --  no variable of the rule or only one inside a not. A `:` begins a
   --  variable when a letter or an underscore follows it and no `:` stands
   --  before it.
   function Message_Problem
     (Item : Rule; Message : String) return Optional_Text.Option;

   --  How many steps a rule may take. A step is one pattern tried on one set
   --  of values, and one item of a list tried in a pattern.
   Step_Limit : constant := 1_000_000;

   --  The rule took Step_Limit steps, or a regular expression gave up.
   Too_Long : exception;

   --  Whether the patterns fit Data in at least one way. Data is what
   --  Note_Model.Data_Tree or Vault_Query gives for a note, and an object of
   --  outcome, summary and data for a result.
   function Fits (Item : Rule; Data : JSON.Value) return Boolean;

   --  One way the patterns fit: the message with its variables replaced, and
   --  the line of the block or section reached last outside a not, or 0. One
   --  is reached by `blocks` or `sections` of the note, or by a pattern that
   --  has it in the first place.
   type Fit is record
      Message : Unbounded_String;
      Line    : Natural := 0;
   end record;

   --  The fits of a rule.
   package Fit_Vectors is new Ada.Containers.Vectors (Positive, Fit);

   --  Each different pair of message and line once, in the order found. In
   --  the message a section is its path, a block its text and the note its
   --  path.
   function Every_Fit
     (Item : Rule; Data : JSON.Value; Message : String)
      return Fit_Vectors.Vector;

   --  The top-level patterns that need only path, folder and file_name, and
   --  the operators on variables these give. When they do not fit a note's
   --  path, Item does not fit the note. It may be empty, and then it fits.
   function Path_Only (Item : Rule) return Rule;

end Synapse.Core.Patterns;
