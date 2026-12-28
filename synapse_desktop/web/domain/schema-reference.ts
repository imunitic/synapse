// What a person needs to write a note schema or an override by hand: the shape of each, the
// attributes of the parts, and how a rule is written. It is the reference of
// `docs/cli/synapse-note-schema.md` and `docs/cli/synapse-schema-rules.md`, cut to what
// the editor needs. `server/schema-reference.test.ts` holds the parts and their attributes to the
// table of the first.

import type { ViewAttribute } from './view-reference.ts'

// A whole schema, or an override of a shipped one.
export type SchemaKind = 'schema' | 'override'

export const SCHEMA_SHAPES: Record<SchemaKind, string> = {
  schema: `-- What kind of note this is.
Schema Name [Version => 1, Description => "What the note is for."] {
   Field schema  [Type => String, Required => True, Const => "name/v1"];
   Field title   [Type => String, Required => True, Min_Length => 1];
   Field note_id [Type => Id, Required => True];

   Heading Title;
   Section Status  [Type => Status, Enum => ["Open", "Closed"]];
   Section Summary;
   Section Details [Required => False];

   Check Filename_Is_Title [Fails_When => [[:note, file_name, :file],
                                           [:note, "title", :title],
                                           [ne, :file, :title]],
                            Message => "the file name must be the title"];
   Lint  Short_Summary     [Fails_When => [["Summary", words, :words],
                                           [gt, :words, 200]],
                            Message => "the Summary has :words words", Severity => Warn];
}`,
  override: `-- Changes to a shipped schema; only the parts named here change.
Override Vault_Note [Version => 1] {
   Section Details      [Required => True];
   Lint    No_Hard_Wrap [Severity => Error];
}`,
}

export const SCHEMA_RULES: Record<SchemaKind, readonly string[]> = {
  schema: [
    'The id comes from the name and the version: `Meeting_Note` with `Version => 1` is `meeting-note/v1`. A note declares it with `schema: meeting-note/v1`.',
    'A part is `Kind Name [attributes];`. A part name is used once, and there is at most one `Heading`, one `Lead` and one `Checklist`.',
    'A note has its sections in the order they are written here. A property the schema does not name is kept and never an error.',
    'At most one part has `Type => Id` and at most one `Type => Status`. A part with `Type => Status` needs `Enum`.',
  ],
  override: [
    'The name and the version are those of the shipped schema it changes.',
    'A part with the name and the kind of one in the schema changes it: only the attributes given here change.',
    'A part with a new name is added, and then needs the attributes its kind requires.',
    'A part cannot be removed. Relax it with `Required => False`, or `Severity => Ignore` for a lint.',
  ],
}

// A part of the schema language.
export interface SchemaPart {
  // The word it starts with, such as `Field`.
  kind: string
  about: string
  attributes: readonly ViewAttribute[]
}

const FAILS_WHEN: ViewAttribute = {
  name: 'Fails_When',
  value: 'a list of patterns',
  meaning: 'What is wrong: it fails when the patterns fit. See Patterns below.',
}

// The older form of a rule, in JsonLogic.
const RULE_ATTRIBUTES: readonly ViewAttribute[] = [
  {
    name: 'Rule',
    value: 'JSON object',
    meaning: 'The older form, in place of `Fails_When`: a JsonLogic rule that has to be true.',
  },
  {
    name: 'When',
    value: 'JSON object, with `Rule`',
    meaning: 'A rule over the note. It runs only when this is true.',
  },
  {
    name: 'For_Each',
    value: 'string, with `Rule`',
    meaning: 'The path of a list, such as `body.blocks`. The rule runs once for each item.',
  },
  {
    name: 'Where',
    value: 'JSON object, with `For_Each`',
    meaning: 'A rule over an item. Items for which it is false are skipped.',
  },
]

export const SCHEMA_PARTS: readonly SchemaPart[] = [
  {
    kind: 'Field',
    about: 'A property of the note.',
    attributes: [
      {
        name: 'Type',
        value: '`String`, `Integer`, `Boolean`, `Timestamp`, `List`, `Id` or `Status`, required',
        meaning:
          '`Id` is the note’s id: it never changes and no other note has it. `Status` is the note’s status and needs `Enum`.',
      },
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `False`.',
      },
      { name: 'Min_Length', value: 'integer, 1 or more', meaning: 'The fewest characters.' },
      { name: 'Const', value: 'string', meaning: 'The one value it may have.' },
      { name: 'Pattern', value: 'string', meaning: 'A pattern the value must match.' },
      { name: 'Enum', value: 'JSON array', meaning: 'The values it may have.' },
      { name: 'Items', value: '`String`', meaning: 'The type of the items of a `List`.' },
      {
        name: 'Fixed',
        value: '`True` or `False`',
        meaning: 'The value must not change once the note is there. Default `False`.',
      },
      {
        name: 'Unique',
        value: '`True` or `False`',
        meaning: 'No other note has this value. Default `False`.',
      },
      {
        name: 'In_Vocabulary',
        value: 'string',
        meaning:
          'Each value stands in this vocabulary file, such as `synapse-tag-vocabulary` for tags.',
      },
      {
        name: 'Update_On',
        value: 'JSON array of command names',
        meaning: 'Which commands set it. For people reading the schema.',
      },
      { name: 'Description', value: 'string', meaning: 'For people reading the schema.' },
    ],
  },
  {
    kind: 'Section',
    about: 'A heading below the title, with its text.',
    attributes: [
      {
        name: 'Title',
        value: 'string',
        meaning: 'The text of the heading. Default: the name, with each `_` read as a space.',
      },
      {
        name: 'Title_Pattern',
        value: 'string',
        meaning: 'A pattern for the heading, in place of `Title`.',
      },
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `True`.',
      },
      {
        name: 'Non_Empty',
        value: '`True` or `False`',
        meaning: 'It must have text. Default `True`, but `False` with `Enum`.',
      },
      {
        name: 'Type',
        value: '`Status`',
        meaning: 'Its text is the note’s status. Needs `Enum`.',
      },
      { name: 'Enum', value: 'JSON array', meaning: 'The texts it may have.' },
      {
        name: 'Under',
        value: 'name',
        meaning: 'The section written earlier that it belongs under, one level deeper.',
      },
      {
        name: 'Level',
        value: 'integer',
        meaning: 'The level of the heading. Default 2, or one below the section it is `Under`.',
      },
      { name: 'Max_Occurs', value: 'integer', meaning: 'How often it may occur.' },
      { name: 'Repeatable', value: '`True` or `False`', meaning: 'It may occur more than once.' },
    ],
  },
  {
    kind: 'Heading',
    about: 'The title of the note, its one `#` heading.',
    attributes: [
      {
        name: 'Equals',
        value: 'string',
        meaning: 'What it equals, such as `frontmatter.title`. For people reading the schema.',
      },
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `True`.',
      },
    ],
  },
  {
    kind: 'Preamble',
    about: 'A quoted line directly under the title, such as `> Design note: …`.',
    attributes: [
      { name: 'Marker', value: 'string, required', meaning: 'What the line starts with.' },
      { name: 'Pattern', value: 'string', meaning: 'A pattern the line must match.' },
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `True`.',
      },
    ],
  },
  {
    kind: 'Lead',
    about: 'The text between the title and the first section.',
    attributes: [
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `True`.',
      },
    ],
  },
  {
    kind: 'Checklist',
    about: 'The `- [ ]` items under a `## Checklist` section.',
    attributes: [
      {
        name: 'Required',
        value: '`True` or `False`',
        meaning: 'The note must have it. Default `True`.',
      },
      { name: 'Min_Items', value: 'integer', meaning: 'The fewest items.' },
      {
        name: 'Nested_Items',
        value: '`True` or `False`',
        meaning: 'Whether items may stand under items. For people reading the schema.',
      },
      {
        name: 'Allowed_Children',
        value: 'JSON array of block kinds',
        meaning: 'What may stand under an item. For people reading the schema.',
      },
    ],
  },
  {
    kind: 'Check',
    about:
      'A rule every write must satisfy. A note that fails it is not written. It has either `Fails_When` or `Rule`.',
    attributes: [
      FAILS_WHEN,
      {
        name: 'Message',
        value: 'string, required',
        meaning:
          'What the writer is told when it fails. A variable of the patterns, such as `:link`, is replaced by its value.',
      },
      { name: 'On', value: '`Create`', meaning: 'It runs only when the note is created.' },
      ...RULE_ATTRIBUTES,
    ],
  },
  {
    kind: 'Lint',
    about: 'A rule that gives advice. It has either `Fails_When` or `Rule`.',
    attributes: [
      FAILS_WHEN,
      {
        name: 'Message',
        value: 'string',
        meaning: 'As for a check. Default: `rule failed: ` and the rule.',
      },
      {
        name: 'Severity',
        value: '`Ignore`, `Warn` or `Error`',
        meaning: '`Error` refuses the write as a check does. Default `Warn`.',
      },
      ...RULE_ATTRIBUTES,
    ],
  },
]

// What a JsonLogic rule can read, by the path after `var`.
export const RULE_PATHS: readonly ViewAttribute[] = [
  {
    name: 'frontmatter.title',
    value: 'string or list',
    meaning: 'A property of the note, by its name.',
  },
  { name: 'filename.stem', value: 'string', meaning: 'The file name without `.md`.' },
  {
    name: 'body.section_names',
    value: 'list',
    meaning: 'The headings of the note.',
  },
  {
    name: 'body.sections.Summary',
    value: '`text`, `line`, `words`, `links`',
    meaning: 'A section by its heading, and `null` when the note has none.',
  },
  {
    name: 'body.blocks',
    value: '`kind`, `text`, `line`, `lines`, `section`, `words`, `links`, `depth`, `checked`',
    meaning:
      'The paragraphs, list items and other blocks, for `For_Each`. There an item is read by its own names, and the note under `note.`, such as `note.frontmatter.status`.',
  },
  {
    name: 'created_epoch, updated_epoch',
    value: 'number',
    meaning: 'The two times as numbers, to compare them.',
  },
]

export const RULE_WORDS =
  'The older form, `Rule => {...}`, says what has to be true instead. It is a JSON object with one operator and its arguments: `==`, `!=`, `<`, `<=`, `>`, `>=`, `!`, `and`, `or`, `xor`, `in`, `all`, `glob`, `regexp`, `starts_with` and `var`, which reads a value of the note. `eq`, `ne`, `lt`, `lte`, `gt`, `gte` and `not` are other names for the first seven.'
