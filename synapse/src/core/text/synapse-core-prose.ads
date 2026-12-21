--  The kind of a line of Markdown, and whether the paragraphs of a text are
--  greedily wrapped at a width.
--
--  Text is split at line feeds; a carriage return at the end of a line is not
--  part of it. Fenced code (a line of three backticks or tildes opens it and
--  the next such line closes it) is never prose.

package Synapse.Core.Prose is

   --  What a single line of Markdown is, on its own.
   type Line_Kind is
     (Blank, Fence, Heading, Quote, Table_Row, List_Item, Indented,
      Paragraph_Line);

   --  Checked in this order: blank (empty after the CR is cut), fence,
   --  indented (first character a space or tab), heading (`#`), quote (`>`),
   --  table row (`|`), list item (`- `, `* `, `+ `, digits then `.` or `)`
   --  and a space), else a paragraph line.
   function Kind_Of_Line (Line : String) return Line_Kind;

   --  Whether a line never counts toward a paragraph: its kind is anything
   --  but a paragraph line.
   function Is_Excluded_Line (Line : String) return Boolean
   is (Kind_Of_Line (Line) /= Paragraph_Line);

   --  True when every paragraph of Text is broken exactly where a greedy word
   --  wrap at Max_Chars would break it: a word goes on the current line when
   --  the line ends at least as near the width with it as without it, and a
   --  tie starts the next line. The decision about the first word that
   --  overshoots is final for its line. A word longer than the width stands
   --  alone on its line.
   function Hard_Wrap (Text : String; Max_Chars : Positive) return Boolean;

end Synapse.Core.Prose;
