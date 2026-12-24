import type { ReactNode } from 'react'
import type { Root } from '../domain/brain-layout.ts'
import { addressOf, isStand, lineOf, tabTitleOf, type BrainEntry } from '../domain/brain.ts'
import type { Page } from '../state/state.ts'

// The marked session or note, with all that the brain holds from it.
export function BrainSourceCard({
  root: { source, label },
  entries,
  onMark,
  onOpen,
}: {
  root: Root
  entries: readonly BrainEntry[]
  onMark: (address: string) => void
  onOpen: (page: Page) => void
}): ReactNode {
  return (
    <section className="card" aria-label="Marked">
      <h2 className="card-title">{source.kind === 'note' ? 'Note' : 'Session'}</h2>
      <p className="brain-text">{label}</p>
      {source.kind === 'session' && (
        <p className="muted small">
          A session of {source.harness}
          {source.day !== '' && `, ${source.day}`}
        </p>
      )}
      {source.kind === 'note' && (
        <div className="row">
          <button
            className="secondary"
            title={source.path}
            onClick={() => onOpen({ kind: 'note', path: source.path })}
          >
            Open the note
          </button>
        </div>
      )}
      <h3 className="form-section">Learned here</h3>
      <ul className="brain-from">
        {entries.map((entry) => (
          <li key={addressOf(entry)}>
            <button className="link brain-line" onClick={() => onMark(addressOf(entry))}>
              {isStand(entry) ? tabTitleOf(entry) : lineOf(entry)}
            </button>
          </li>
        ))}
      </ul>
    </section>
  )
}
