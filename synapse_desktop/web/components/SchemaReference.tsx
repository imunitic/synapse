import {
  RULE_PATHS,
  RULE_WORDS,
  SCHEMA_PARTS,
  SCHEMA_RULES,
  SCHEMA_SHAPES,
  type SchemaKind,
} from '../domain/schema-reference.ts'
import { AttributeTable, LanguageReference, RuleList, withCode } from './LanguageReference.tsx'
import { PatternReference } from './PatternReference.tsx'

// What to know to read or write a note schema, or an override of one: its shape, the attributes of
// each part, and how the rule of a check or a lint is written.
export function SchemaReference({ kind }: { kind: SchemaKind }) {
  return (
    <LanguageReference
      kind={kind}
      about={`The shape, the parts and the rules of ${kind === 'schema' ? 'a schema' : 'an override'}.`}
    >
      <h3 className="card-title">Shape</h3>
      <pre
        className="mono small dsl-shape"
        aria-label={kind === 'schema' ? 'A schema' : 'An override'}
      >
        {SCHEMA_SHAPES[kind]}
      </pre>
      <RuleList rules={SCHEMA_RULES[kind]} />
      {SCHEMA_PARTS.map((part) => (
        <section key={part.kind} aria-label={part.kind}>
          <h3 className="card-title">{part.kind}</h3>
          <p className="small">{withCode(part.about)}</p>
          <AttributeTable label={`Attributes of ${part.kind}`} attributes={part.attributes} />
        </section>
      ))}
      <PatternReference
        kind="note"
        use="The rule of a check or a lint, after `Fails_When =>`. It fails when the patterns fit. A property has to be a `Field` of the schema."
      />
      <h3 className="card-title">JsonLogic</h3>
      <p className="small">{withCode(RULE_WORDS)}</p>
      <AttributeTable label="What a rule can read" first="Path" attributes={RULE_PATHS} />
    </LanguageReference>
  )
}
