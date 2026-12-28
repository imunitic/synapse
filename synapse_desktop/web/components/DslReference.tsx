// The reference of the definition language, beside an editor.

import {
  attributesFor,
  DSL_RULES,
  DSL_SHAPES,
  type DslKind,
  type DslWhere,
} from '../domain/dsl-reference.ts'
import { LanguageReference, RuleList } from './LanguageReference.tsx'
import { PatternReference } from './PatternReference.tsx'

const ON: Record<DslWhere, string> = {
  pipeline: 'pipeline',
  step: 'step',
  edge: 'edge',
  system: 'system',
  agent: 'agent',
  prompt: 'prompt',
}

// What to know to write a definition by hand, kept closed until it is wanted: its shape, the
// attributes it may carry and the rules it is held to.
export function DslReference({ kind }: { kind: DslKind }) {
  const attributes = attributesFor(kind)
  return (
    <LanguageReference
      kind={kind}
      about={`The shape, the attributes and the rules for writing a ${kind} by hand.`}
    >
      <h3 className="card-title">Shape</h3>
      <pre className="mono small dsl-shape" aria-label={`A ${kind}`}>
        {DSL_SHAPES[kind]}
      </pre>
      <h3 className="card-title">Attributes</h3>
      <table className="dsl-table" aria-label="Attributes">
        <thead>
          <tr>
            <th scope="col">Attribute</th>
            {kind === 'pipeline' && <th scope="col">On</th>}
            <th scope="col">Value</th>
            <th scope="col">Meaning</th>
          </tr>
        </thead>
        <tbody>
          {attributes.map((a) => (
            <tr key={a.name}>
              <th scope="row" className="mono">
                {a.name}
              </th>
              {kind === 'pipeline' && <td>{a.on.map((w) => ON[w]).join(', ')}</td>}
              <td>{a.value}</td>
              <td>{a.meaning}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <h3 className="card-title">Rules</h3>
      <RuleList rules={DSL_RULES[kind]} />
      {kind === 'pipeline' && (
        <PatternReference
          kind="result"
          use="A guard after `When =>` that says more than one outcome. The edge may be taken when the patterns fit."
        />
      )}
    </LanguageReference>
  )
}
