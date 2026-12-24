import {
  REPORT_ATTRIBUTES,
  SECTION_ATTRIBUTES,
  SECTION_RULES,
  VIEW_ATTRIBUTES,
  VIEW_SHAPES,
} from '../domain/view-reference.ts'
import type { ViewKind } from '../domain/views.ts'
import { AttributeTable, LanguageReference, RuleList } from './LanguageReference.tsx'
import { PatternReference } from './PatternReference.tsx'

// What to know to write a view or a report by hand: its shape and the attributes it takes. A report
// also shows those of its sections, and a view's, which a section may write inline.
export function ViewReference({ kind }: { kind: ViewKind }) {
  return (
    <LanguageReference kind={kind} about={`The shape and the attributes of a ${kind}.`} open>
      <h3 className="card-title">Shape</h3>
      <pre className="mono small dsl-shape" aria-label={`A ${kind}`}>
        {VIEW_SHAPES[kind]}
      </pre>
      {kind === 'report' && (
        <>
          <h3 className="card-title">Report</h3>
          <AttributeTable label="Attributes of a report" attributes={REPORT_ATTRIBUTES} />
          <h3 className="card-title">Section</h3>
          <AttributeTable label="Attributes of a section" attributes={SECTION_ATTRIBUTES} />
          <RuleList rules={SECTION_RULES} />
        </>
      )}
      <h3 className="card-title">View</h3>
      <AttributeTable label="Attributes of a view" attributes={VIEW_ATTRIBUTES} />
      <PatternReference
        kind="note"
        use="The rule after `Where =>`. A note is a row, once, when the patterns fit it."
      />
    </LanguageReference>
  )
}
