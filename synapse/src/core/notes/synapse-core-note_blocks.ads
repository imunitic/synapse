with Synapse.Core.JSON;

--  The blocks and sections of a note body, as data for rules and views.
--
--  The body is read line by line with `Prose.Kind_Of_Line`, so a paragraph
--  here is exactly a run of paragraph lines outside fences. A block is one
--  of:
--
--  - `paragraph`: consecutive paragraph lines outside fences; `text` is
--    the lines joined with one space.
--  - `heading`: one heading line; `text` is its title without the `#`s,
--    and its `section` is the path the heading opens.
--  - `quote`: consecutive `>` lines; `text` is each line without the `>`
--    and one space, joined with one space.
--  - `table_row`: one `|` line, `text` as written.
--  - `code`: an opening fence to its closing fence, or to the end of the
--    body; `text` is the lines between the fences joined with a line feed,
--    `line` the opening fence.
--  - `list_item` and `task_item`: a list-marker line at column zero or
--    indented, with the indented lines after it that are neither a fence nor
--    a list-marker line, blank lines between them allowed, up to a line at
--    column zero or a fence. `text` is the item without its marker (and
--    without `[ ] `, `[x] ` or `[X] ` for a task item), its lines joined with
--    one space. `depth` is 0 at column zero and 1 more for every 2 spaces or
--    1 tab of indentation. A task item is `- [ ] `, `- [x] ` or `- [X] `
--    (also with `*` or `+`) and has `checked`.
--
--  Any other line, such as an indented line after no list item or a `#`
--  line that is not a heading, belongs to no block.
--
--  Every block has `line`, its first line counted from 1 in the whole note
--  file; `lines`, the number of lines from its first to its last non-blank
--  line; `section`, the heading path below the H1 as `vault-patch` names it
--  (`Approach::Alternatives considered`), "" above the first `##` and for
--  the H1 itself; `words`, the runs of characters in `text` that are not a
--  space, tab or line feed; and `links`, the targets of the wikilinks in
--  its lines, each normalized (`Wikilinks.Normalize_Target`), each once, in
--  order, an empty target left out.

package Synapse.Core.Note_Blocks with SPARK_Mode => Off is

   --  `body.blocks`: the blocks of Body in order, each an object with
   --  kind, text, line, lines, section, words, links, and depth for a list
   --  or task item, checked for a task item. First_Line is the line
   --  number of Body's first line in the note file.
   function Blocks_JSON
     (Body_Text : String; First_Line : Positive) return JSON.Value;

   --  `body.sections`: an object from each section's heading path to
   --  text, line, words and links. A section is a heading below the H1 and
   --  its own content up to the next heading of any level, blank lines and
   --  spaces trimmed at both ends; its `line` is the heading's line. When two
   --  sections have the same path, the first one is kept.
   function Sections_JSON
     (Body_Text : String; First_Line : Positive) return JSON.Value;

end Synapse.Core.Note_Blocks;
