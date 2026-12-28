// How a rule is written as a list of patterns, for the language references of schemas, views,
// reports and pipelines. It is the reference of `docs/cli/synapse-schema-rules.md`, cut to what
// the editor needs. `server/pattern-reference.test.ts` holds the names and the operators to that
// page and to the source of the language.

// What a rule starts at: `:note` in a schema, a view and a report, `:result` in a pipeline.
export type PatternKind = 'note' | 'result'

// A name a pattern can use.
export interface PatternName {
  of: 'note' | 'section' | 'block' | 'result'
  name: string
  gives: string
}

export const PATTERN_NAMES: readonly PatternName[] = [
  { of: 'note', name: 'path', gives: 'a text: the path in the vault' },
  { of: 'note', name: 'folder', gives: 'a text: the first folder of the path, such as `tasks`' },
  { of: 'note', name: 'file_name', gives: 'a text: the name of the file without `.md`' },
  { of: 'note', name: 'content', gives: 'a text: the whole note, frontmatter included' },
  { of: 'note', name: 'created_epoch', gives: 'a number: the time in `created`, in seconds' },
  { of: 'note', name: 'updated_epoch', gives: 'a number: the time in `updated`, in seconds' },
  { of: 'note', name: 'sections', gives: 'each section, as its heading path' },
  { of: 'note', name: 'blocks', gives: 'each block, in order' },
  { of: 'section', name: 'text', gives: 'a text: what stands under its heading' },
  { of: 'section', name: 'words', gives: 'a number: how many words that text has' },
  { of: 'section', name: 'line', gives: 'a number: the line of its heading in the file' },
  { of: 'section', name: 'links', gives: 'each link in it, a text' },
  {
    of: 'block',
    name: 'kind',
    gives:
      'a text: `paragraph`, `heading`, `quote`, `table_row`, `code`, `list_item` or `task_item`',
  },
  { of: 'block', name: 'text', gives: 'a text: the block without its markers' },
  { of: 'block', name: 'words', gives: 'a number: how many words that text has' },
  { of: 'block', name: 'line', gives: 'a number: its first line in the file' },
  { of: 'block', name: 'lines', gives: 'a number: how many lines it is written over' },
  { of: 'block', name: 'section', gives: 'the section it is in, as its heading path' },
  { of: 'block', name: 'links', gives: 'each link in it, a text' },
  { of: 'block', name: 'depth', gives: 'a number: how deep a list or task item is nested, from 0' },
  { of: 'block', name: 'checked', gives: '`True` or `False`, for a task item only' },
  { of: 'result', name: 'outcome', gives: 'a text: the outcome the step ended with' },
  { of: 'result', name: 'summary', gives: 'a text: what the step says it did' },
]

export const PATTERN_OPERATORS: readonly { name: string; meaning: string }[] = [
  { name: 'eq', meaning: 'The first value is equal to the second.' },
  { name: 'ne', meaning: 'The first value is not equal to the second.' },
  { name: 'lt', meaning: 'The first value is less than the second.' },
  { name: 'lte', meaning: 'The first value is less than or equal to the second.' },
  { name: 'gt', meaning: 'The first value is greater than the second.' },
  { name: 'gte', meaning: 'The first value is greater than or equal to the second.' },
  { name: 'contains', meaning: 'The first text has the second in it.' },
  { name: 'starts_with', meaning: 'The first text begins with the second.' },
  { name: 'matches', meaning: 'The first text fits the regular expression in the second.' },
  { name: 'glob', meaning: 'The first text fits the glob in the second.' },
  { name: 'not', meaning: 'Nothing fits all the patterns in it.' },
]

export const PATTERN_RULES: Record<PatternKind, readonly string[]> = {
  note: [
    'A pattern is `[thing, name, value]` or `[operator, value, value]`. All patterns of a rule have to fit, and they are read from top to bottom.',
    'A rule starts at `:note`, or at a section by its heading in quotes. Another variable, such as `:block`, gets its value in the last place of a pattern and can stand in a first place only below it.',
    'A name without quotes is one of the table below. A name in quotes is a property of the note.',
    'What the note does not have fits nothing. There is no `or`: write a list of values, or two rules.',
  ],
  result: [
    'A pattern is `[thing, name, value]` or `[operator, value, value]`. All patterns of a rule have to fit, and they are read from top to bottom.',
    'A rule starts at `:result`, the result of the step the edge leaves. Another variable, such as `:count`, gets its value in the last place of a pattern and can be used only below it.',
    'A name without quotes is one of the table below. A name in quotes is a field of the result’s `data`.',
    'What the result does not have fits nothing. There is no `or`: write a list of values, or two edges.',
  ],
}

// Each form of a pattern once. rule is a whole list of patterns that the checker takes as it is.
export const PATTERN_EXAMPLES: Record<PatternKind, readonly { says: string; rule: string }[]> = {
  note: [
    { says: 'A name: the note is in the folder `tasks`.', rule: '[[:note, folder, "tasks"]]' },
    {
      says: 'A property, in quotes: the title is `Index`.',
      rule: '[[:note, "title", "Index"]]',
    },
    {
      says: 'A list means one of these: the note is in `tasks` or in `designs`.',
      rule: '[[:note, folder, ["tasks", "designs"]]]',
    },
    {
      says: 'A variable and an operator: the file name is not the title.',
      rule: '[[:note, file_name, :file],\n [:note, "title", :title],\n [ne, :file, :title]]',
    },
    {
      says: 'A section by its heading: the Summary has more than 200 words.',
      rule: '[["Summary", words, :words],\n [gt, :words, 200]]',
    },
    {
      says: 'Each block of the note: a paragraph is wrapped by hand.',
      rule: '[[:note, blocks, :block],\n [:block, kind, "paragraph"],\n [:block, lines, :lines],\n [gt, :lines, 1]]',
    },
    {
      says: '`not`: the Summary is empty, or there is none.',
      rule: '[[not, ["Summary", words, :words], [gt, :words, 0]]]',
    },
  ],
  result: [
    {
      says: 'A name: the outcome is `Done`, the same as `When => Done`.',
      rule: '[[:result, outcome, "Done"]]',
    },
    {
      says: 'A list means one of these: the outcome is `Failed` or `Blocked`.',
      rule: '[[:result, outcome, ["Failed", "Blocked"]]]',
    },
    {
      says: 'A field of `data`, in quotes, a variable and an operator: `failing` is more than 0.',
      rule: '[[:result, "failing", :count],\n [gt, :count, 0]]',
    },
    {
      says: '`not`: the result has no field `problems`, or an empty list there.',
      rule: '[[not, [:result, "problems", :problem]]]',
    },
  ],
}
