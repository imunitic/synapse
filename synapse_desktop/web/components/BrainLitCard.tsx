// The card beside the brain's map about one entry.

import type { ReactNode } from 'react'
import { wokenText } from '../domain/brain-entry.ts'
import type { Happening } from '../domain/brain-day.ts'
import {
  addressOf,
  isStand,
  lineOf,
  tabTitleOf,
  topicLabel,
  type BrainEntry,
} from '../domain/brain.ts'
import { formatStartTime } from '../domain/format.ts'
import type { Page } from '../state/state.ts'
import { EntryActions, EntryCues, EntrySource } from './BrainEntryParts.tsx'

// What lit it, and when: the same words as `wokenText`, for a time of the day.
function litText({ event, at }: Happening): string {
  const time = formatStartTime(new Date(at).toISOString())
  return event.cue === '' ? time : `“${event.cue}”, ${time}`
}

function Gone({ topic, lit }: { topic: string | null; lit: Happening | null }) {
  return (
    <>
      <p>The brain no longer holds this entry.</p>
      <dl className="facts">
        {topic !== null && (
          <>
            <dt>Topic</dt>
            <dd>{topicLabel(topic)}</dd>
          </>
        )}
        {lit !== null && (
          <>
            <dt>Woken last by</dt>
            <dd>{litText(lit)}</dd>
          </>
        )}
      </dl>
    </>
  )
}

function Held({
  entry,
  woken,
  onOpen,
  onBusy,
  onChanged,
  onForgotten,
}: {
  entry: BrainEntry
  woken: string
  onOpen: (page: Page) => void
  onBusy: (busy: boolean) => void
  onChanged: () => void
  onForgotten: () => void
}) {
  // Only a fragment's text says what it is about.
  const heading = isStand(entry) ? tabTitleOf(entry) : lineOf(entry)
  return (
    <>
      {entry.type !== 'fragment' && <p className="brain-line muted">{heading}</p>}
      <p className="brain-text">{entry.text}</p>
      <dl className="facts">
        <dt>Woken last by</dt>
        <dd>{woken}</dd>
        <dt>Topic</dt>
        <dd>{topicLabel(entry.topic)}</dd>
        <dt>Source</dt>
        <dd>
          <EntrySource entry={entry} onOpen={onOpen} />
        </dd>
      </dl>
      <EntryCues cues={entry.cues} />
      <EntryActions entry={entry} onBusy={onBusy} onChanged={onChanged} onForgotten={onForgotten} />
    </>
  )
}

// The marked entry, or the one that was lit last.
export function BrainLitCard({
  marked,
  loading,
  entry,
  topic,
  lit,
  past,
  now,
  onOpen,
  onBusy,
  onChanged,
  onForgotten,
}: {
  marked: boolean
  // What happened on the day is not read yet.
  loading: boolean
  // Undefined when the brain does not hold it, or when nothing was lit.
  entry: BrainEntry | undefined
  // Of what is not held, null when it is not known.
  topic: string | null
  // What lit it last up to the shown time.
  lit: Happening | null
  // A time of the day is shown, and not now.
  past: boolean
  now: number
  onOpen: (page: Page) => void
  onBusy: (busy: boolean) => void
  onChanged: () => void
  onForgotten: () => void
}): ReactNode {
  const title = marked ? 'Marked' : 'Lit last'
  const content = () => {
    if (entry !== undefined) {
      const pastText = lit === null ? 'Nothing on this day until then' : litText(lit)
      return (
        <Held
          // What was asked or went wrong for one entry is not for the next.
          key={addressOf(entry)}
          entry={entry}
          woken={past ? pastText : wokenText(entry, new Date(now))}
          onOpen={onOpen}
          onBusy={onBusy}
          onChanged={onChanged}
          onForgotten={onForgotten}
        />
      )
    }
    if (marked || lit !== null) return <Gone topic={topic} lit={lit} />
    return <p className="muted">{loading ? 'Loading…' : 'Nothing was used in this time.'}</p>
  }
  return (
    <section className="card" aria-label={title}>
      <h2 className="card-title">{title}</h2>
      {content()}
    </section>
  )
}
