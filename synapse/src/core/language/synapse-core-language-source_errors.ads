with Ada.Strings.Unbounded;

with Synapse.Core.Options;

--  What is wrong with a piece of source in the language of `.synapse` files
--  and where: a message and a line and column counted from 1, and the file it
--  is in when it came from one. The lexer, the parser, the loading of
--  definitions and their validation all report in this one shape.

package Synapse.Core.Language.Source_Errors is

   --  One problem and its place.
   type Source_Error is record
      Message : Ada.Strings.Unbounded.Unbounded_String;
      Line    : Positive := 1;
      Column  : Positive := 1;
      File    : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  A source error, or none: what a check returns that finds the first
   --  problem or nothing. Every language uses this one instance, so an
   --  option from one package is the type another expects.
   package Error_Options is new Synapse.Core.Options (Source_Error);

   --  A source error with no file.
   function Make
     (Message : String; Line, Column : Positive) return Source_Error;

   --  The same error, said to be in File.
   function With_File
     (Error : Source_Error; File : String) return Source_Error;

   --  `line:column: message`, or `file:line:column: message` with a file.
   function Image (Error : Source_Error) return String;

end Synapse.Core.Language.Source_Errors;
