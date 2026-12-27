// The data a step reported, each value shown by its shape, the same way for every field and at
// every depth. No field name means anything here. A declared name has the field's description as
// its tooltip.

import { shapeOf } from '../domain/outcome-data.ts'
import type { InputField } from '../domain/pipelines.ts'
import { fieldNamed, itemFields } from '../domain/step-data.ts'
import { MarkdownText } from './MarkdownText.tsx'

// `field` declares the name the value stands at. `names` declare the names of the value itself,
// when it is an object in a list.
function Value({
  value,
  field,
  names = [],
}: {
  value: unknown
  field?: InputField | undefined
  names?: InputField[]
}) {
  const shape = shapeOf(value)
  switch (shape.kind) {
    case 'text':
      return <MarkdownText text={shape.text} />
    case 'plain':
      return <span className="mono">{shape.text}</span>
    case 'list':
      return shape.items.length === 0 ? null : (
        <ol className="data-list">
          {shape.items.map((item, i) => (
            <li key={i}>
              <Value value={item} names={itemFields(field)} />
            </li>
          ))}
        </ol>
      )
    case 'object':
      return <Rows rows={shape.rows} fields={names} />
  }
}

// A single value stands beside its name; a list or an object stands below it.
function Rows({ rows, fields }: { rows: [string, unknown][]; fields: InputField[] }) {
  if (rows.length === 0) return null
  return (
    <dl className="data-rows">
      {rows.map(([name, value]) => {
        const { kind } = shapeOf(value)
        const field = fieldNamed(fields, name)
        return (
          <div key={name} data-nested={kind === 'list' || kind === 'object'}>
            <dt className="mono" title={field?.description || undefined}>
              {name}
            </dt>
            <dd>
              <Value value={value} field={field} />
            </dd>
          </div>
        )
      })}
    </dl>
  )
}

// The data of a step's outcome as rows of names and values; nothing when there is none.
export function OutcomeData({
  data,
  fields,
}: {
  data: Record<string, unknown>
  fields: InputField[]
}) {
  const rows = Object.entries(data)
  if (rows.length === 0) return null
  return (
    <div className="outcome-data" role="group" aria-label="Data">
      <Rows rows={rows} fields={fields} />
    </div>
  )
}
