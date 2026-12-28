import type { ReactNode } from 'react'
import type { ViewAttribute } from '../domain/view-reference.ts'

// The parts that the language references of pipelines, views and schemas share.

// A sentence with its `code` in the type of code.
export function withCode(text: string): ReactNode[] {
  return text.split('`').map((part, i) => (i % 2 === 1 ? <code key={i}>{part}</code> : part))
}

// The card, which folds: what it is about stays in sight.
export function LanguageReference({
  kind,
  about,
  open = false,
  children,
}: {
  kind: string
  about: string
  open?: boolean
  children: ReactNode
}) {
  return (
    <details className="convention dsl-reference" data-kind={kind} open={open}>
      <summary>
        <span className="convention-title">Language reference</span>
        <span className="muted small convention-about">{about}</span>
      </summary>
      <div className="convention-body">{children}</div>
    </details>
  )
}

// A table of attributes: each with the value it takes and what it means.
export function AttributeTable({
  label,
  first = 'Attribute',
  attributes,
}: {
  label: string
  // The heading of the first column.
  first?: string
  attributes: readonly ViewAttribute[]
}) {
  return (
    <table className="dsl-table" aria-label={label}>
      <thead>
        <tr>
          <th scope="col">{first}</th>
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

// A list of the rules a text is held to.
export function RuleList({ rules }: { rules: readonly string[] }) {
  return (
    <ul className="dsl-rules">
      {rules.map((rule) => (
        <li key={rule}>{withCode(rule)}</li>
      ))}
    </ul>
  )
}
