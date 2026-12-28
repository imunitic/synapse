// The page of one entry of the brain.

import { useState } from 'react'
import { EntryActions, EntryCues, EntrySource } from '../components/BrainEntryParts.tsx'
import { BrainOff } from '../components/BrainOff.tsx'
import { certaintyText, dueText, factsOf, wokenText } from '../domain/brain-entry.ts'
import {
  addressOf,
  dayOf,
  entryAt,
  lineOf,
  tabTitleOf,
  topicLabel,
  type BrainEntry,
} from '../domain/brain.ts'
import { useBrain } from '../state/brain.ts'
import type { Page } from '../state/state.ts'

function Entry({
  entry,
  linked,
  onOpen,
  onChanged,
  onForgotten,
}: {
  entry: BrainEntry
  linked: BrainEntry[]
  onOpen: (page: Page) => void
  onChanged: () => void
  onForgotten: () => void
}) {
  const facts = factsOf(entry)
  const day = dayOf(entry)
  const due = dueText(entry)

  return (
    <div className="page">
      <p className="eyebrow">Brain</p>
      <h1 className="page-title">{entry.type === 'fragment' ? 'Fragment' : tabTitleOf(entry)}</h1>
      <section className="card" aria-label="Text">
        <p className="brain-text">{entry.text}</p>
      </section>
      <EntryActions entry={entry} onChanged={onChanged} onForgotten={onForgotten} />
      <section className="card" aria-label="About">
        <h2 className="card-title">About</h2>
        <dl className="facts">
          <dt>Topic</dt>
          <dd>{topicLabel(entry.topic)}</dd>
          {day !== '' && (
            <>
              <dt>Day</dt>
              <dd>{day}</dd>
            </>
          )}
          {due !== null && (
            <>
              <dt>Due</dt>
              <dd>{due}</dd>
            </>
          )}
          {facts.length > 0 && (
            <>
              <dt>It is</dt>
              <dd>{facts.join(', ')}</dd>
            </>
          )}
          <dt>How sure</dt>
          <dd>{certaintyText(entry)}</dd>
          <dt>Source</dt>
          <dd>
            <EntrySource entry={entry} onOpen={onOpen} />
          </dd>
        </dl>
      </section>
      <section className="card" aria-label="What wakes it">
        <h2 className="card-title">What wakes it</h2>
        <EntryCues cues={entry.cues} />
        <dl className="facts">
          <dt>Woken last by</dt>
          <dd>{wokenText(entry, new Date())}</dd>
        </dl>
      </section>
      {linked.length > 0 && (
        <section className="card" aria-label="Linked to">
          <h2 className="card-title">Linked to</h2>
          <ul className="used-by">
            {linked.map((other) => (
              <li key={other.id}>
                <button
                  className="link brain-line"
                  onClick={() =>
                    onOpen({ kind: 'brain-entry', id: addressOf(other), title: tabTitleOf(other) })
                  }
                >
                  {lineOf(other)}
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  )
}

// One entry of the brain with all that is known of it. Looking at it changes nothing: only Pin,
// Unpin and Forget write to the brain.
export function BrainEntryPage({ id, onOpen }: { id: string; onOpen: (page: Page) => void }) {
  const { list, reload } = useBrain()
  // Hides a forgotten entry only until the list is read again: the same text learned again has the
  // same id, and then this tab shows it.
  const [forgotten, setForgotten] = useState(false)
  const [lastList, setLastList] = useState(list)
  if (list !== lastList) {
    setLastList(list)
    setForgotten(false)
  }

  if (list.status === 'loading') return <p className="muted">Loading…</p>
  if (list.status === 'failed') {
    return <p role="alert">Could not read the brain: {list.error}</p>
  }
  if (list.data.state === 'off') return <BrainOff />
  const { entries } = list.data
  const entry = entryAt(entries, id)
  if (forgotten || entry === undefined) {
    return <p role="status">The brain no longer holds this entry.</p>
  }
  return (
    <Entry
      entry={entry}
      linked={entries.filter((each) => entry.links.includes(each.id))}
      onOpen={onOpen}
      onChanged={reload}
      onForgotten={() => {
        setForgotten(true)
        reload()
      }}
    />
  )
}
