// What a person needs to write a view or a report by hand: its shape, and the attributes of a view,
// a report and a section of a report. It is the reference of `docs/cli/synapse-vault-views.md`,
// cut to what the editor needs.

import type { ViewKind } from './views.ts'

// An attribute of a view or report definition.
export interface ViewAttribute {
  name: string
  value: string
  meaning: string
}

export const VIEW_SHAPES: Record<ViewKind, string> = {
  view: `View Name [Description => "...",
   Where  => [[:note, folder, "tasks"], [:note, "status", "TODO"]],
   Fields => ["frontmatter.title"]];`,
  report: `Report Name [Description => "..."] {
   Section_Id [View => Name_Of_A_View, Title => "..."];
   Other_Id   [Where  => [[:note, folder, "designs"]],
               Fields => ["frontmatter.title"]];
}`,
}

export const VIEW_ATTRIBUTES: readonly ViewAttribute[] = [
  {
    name: 'Description',
    value: 'string, optional',
    meaning: 'One line on what the view shows.',
  },
  {
    name: 'Where',
    value: 'a list of patterns or a JSON object, required',
    meaning:
      'Which notes are rows: those the patterns fit. See Patterns below. A JSON object is the older form, a JsonLogic rule over `path`, `frontmatter`, `tags` and `content`.',
  },
  {
    name: 'Fields',
    value: 'JSON array of strings, required',
    meaning:
      'The values each row shows, as field paths such as `frontmatter.title`. `[]` shows the path alone.',
  },
  {
    name: 'Sort',
    value: 'string, optional',
    meaning: 'A field path to sort the rows by. Without it, rows come in the store’s order.',
  },
  {
    name: 'Order',
    value: '`Ascending` or `Descending`, optional',
    meaning: 'The sort order. Default `Ascending`.',
  },
  {
    name: 'Limit',
    value: 'integer, 1 or more, optional',
    meaning: 'Keep only the first rows, after sorting.',
  },
]

export const REPORT_ATTRIBUTES: readonly ViewAttribute[] = [
  {
    name: 'Description',
    value: 'string, optional',
    meaning: 'One line on what the report shows.',
  },
]

export const SECTION_ATTRIBUTES: readonly ViewAttribute[] = [
  { name: 'View', value: 'name', meaning: 'The view this section runs.' },
  {
    name: 'Title',
    value: 'string',
    meaning: 'The heading of the section. Default: the id, with each `_` read as a space.',
  },
  {
    name: 'Where, Fields, Sort, Order, Limit',
    value: 'as for a view',
    meaning: 'The section’s own rule, in place of `View`.',
  },
]

export const SECTION_RULES: readonly string[] = [
  'A section gives either `View` or `Where`, not both.',
  'A section with `View` takes no other view attribute; only `Title` may be added.',
  'A section with `Where` also needs `Fields`.',
  'Two sections of one report cannot have the same id.',
]
