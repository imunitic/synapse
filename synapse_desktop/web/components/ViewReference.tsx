import type { ReactNode } from 'react'
import {
  REPORT_ATTRIBUTES,
  SECTION_ATTRIBUTES,
  SECTION_RULES,
  VIEW_ATTRIBUTES,
  VIEW_SHAPES,
  type ViewAttribute,
} from '../domain/view-reference.ts'
import type { ViewKind } from '../domain/views.ts'

// A sentence with its `code` in the type of code.
function withCode(text: string): ReactNode[] {
  return text.split('`').map((part, i) => (i % 2 === 1 ? <code key={i}>{part}</code> : part))
}

function Attributes({
  label,
  attributes,
}: {
  label: string
  attributes: readonly ViewAttribute[]
}) {
  return (
    <table className="dsl-table" aria-label={label}>
      <thead>
        <tr>
          <th scope="col">Attribute</th>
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
            <td>{withCode(a.value)}</td>
            <td>{withCode(a.meaning)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

// What to know to write a view or a report by hand: its shape and the attributes it takes. A report
// also shows those of its sections, and a view's, which a section may write inline.
export function ViewReference({ kind }: { kind: ViewKind }) {
  return (
    <details className="convention dsl-reference" data-kind={kind} open>
      <summary>
        <span className="convention-title">Language reference</span>
        <span className="muted small convention-about">
          The shape and the attributes of a {kind}.
        </span>
      </summary>
      <div className="convention-body">
        <h3 className="card-title">Shape</h3>
        <pre className="mono small dsl-shape" aria-label={`A ${kind}`}>
          {VIEW_SHAPES[kind]}
        </pre>
        {kind === 'report' && (
          <>
            <h3 className="card-title">Report</h3>
            <Attributes label="Attributes of a report" attributes={REPORT_ATTRIBUTES} />
            <h3 className="card-title">Section</h3>
            <Attributes label="Attributes of a section" attributes={SECTION_ATTRIBUTES} />
            <ul className="dsl-rules">
              {SECTION_RULES.map((rule) => (
                <li key={rule}>{withCode(rule)}</li>
              ))}
            </ul>
          </>
        )}
        <h3 className="card-title">View</h3>
        <Attributes label="Attributes of a view" attributes={VIEW_ATTRIBUTES} />
      </div>
    </details>
  )
}
