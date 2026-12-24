import { useEffect, useRef, useState } from 'react'
import { certaintyText, factsOf, whyNoForget, whyNoPin, wokenText } from '../domain/brain-entry.ts'
import {
  addressOf,
  dayOf,
  entryAt,
  forgetEntry,
  lineOf,
  pinEntry,
  sourceOf,
  tabTitleOf,
  type BrainCue,
  type BrainEntry,
} from '../domain/brain.ts'
import { titleOf } from '../domain/notes.ts'
import { useBrain } from '../state/brain.ts'
import type { Page } from '../state/state.ts'
import { transport } from '../transport/index.ts'

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Asks before the entry is deleted. A failure is said here, and the entry stays.
function ForgetDialog({
  entry,
  onClose,
  onForgotten,
}: {
  entry: BrainEntry
  onClose: () => void
  onForgotten: () => void
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    dialog.current?.showModal()
  }, [])

  async function forget() {
    setBusy(true)
    setError(null)
    try {
      await forgetEntry(transport, entry.id)
      onForgotten()
    } catch (failure) {
      setError(messageOf(failure))
      setBusy(false)
    }
  }

  return (
    <dialog ref={dialog} className="dialog" aria-labelledby="forget-title" onClose={onClose}>
      <form
        onSubmit={(event) => {
          event.preventDefault()
          void forget()
        }}
      >
        <h2 id="forget-title" className="card-title">
          Forget this {entry.type}?
        </h2>
        <p className="brain-line">{lineOf(entry)}</p>
        <p>This cannot be taken back.</p>
        {error !== null && (
          <p className="error" role="alert">
            {error}
          </p>
        )}
        <div className="row end dialog-actions">
          {/* The first control, so the dialog opens with the focus on it. */}
          <button type="button" className="secondary" onClick={() => dialog.current?.close()}>
            Cancel
          </button>
          <button type="submit" className="danger" disabled={busy}>
            {busy ? 'Forgetting…' : 'Forget'}
          </button>
        </div>
      </form>
    </dialog>
  )
}

function Source({ entry, onOpen }: { entry: BrainEntry; onOpen: (page: Page) => void }) {
  const source = sourceOf(entry)
  switch (source.kind) {
    case 'note':
      return (
        <button
          className="link"
          title={source.path}
          onClick={() => onOpen({ kind: 'note', path: source.path })}
        >
          {titleOf(source.path)}
        </button>
      )
    case 'session':
      return (
        <>
          A session of {source.harness}
          {source.day !== '' && `, ${source.day}`}
        </>
      )
    case 'none':
      return <span className="muted">Not known</span>
  }
}

function Cues({ cues }: { cues: BrainCue[] }) {
  if (cues.length === 0) return <p className="muted">It has no cues.</p>
  return (
    <table className="dsl-table" aria-label="Cues">
      <thead>
        <tr>
          <th scope="col">Cue</th>
          <th scope="col">Came up</th>
          <th scope="col">Helped</th>
        </tr>
      </thead>
      <tbody>
        {cues.map((cue) => (
          <tr key={cue.id}>
            <td>{cue.words}</td>
            <td>{cue.fired}</td>
            <td>{cue.helped}</td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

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
  const [asking, setAsking] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const pinning = useRef(false)

  const noPin = whyNoPin(entry)
  const noForget = whyNoForget(entry)
  const facts = factsOf(entry)
  const day = dayOf(entry)

  // The button is not disabled meanwhile, which would take the focus from it.
  async function togglePin() {
    if (pinning.current) return
    pinning.current = true
    setError(null)
    try {
      await pinEntry(transport, entry.id, !entry.pinned)
      onChanged()
    } catch (failure) {
      setError(messageOf(failure))
    } finally {
      pinning.current = false
    }
  }

  return (
    <div className="page">
      <p className="eyebrow">Brain</p>
      <h1 className="page-title">{entry.type === 'experience' ? tabTitleOf(entry) : 'Fragment'}</h1>
      <section className="card" aria-label="Text">
        <p className="brain-text">{entry.text}</p>
      </section>
      <div className="row">
        {entry.type === 'fragment' && (
          <button
            className="secondary"
            disabled={noPin !== null}
            aria-describedby={noPin === null ? undefined : 'why-no-pin'}
            onClick={() => void togglePin()}
          >
            {entry.pinned ? 'Unpin' : 'Pin'}
          </button>
        )}
        <button
          className="secondary"
          disabled={noForget !== null}
          aria-describedby={noForget === null ? undefined : 'why-no-forget'}
          onClick={() => setAsking(true)}
        >
          Forget…
        </button>
        {entry.type === 'fragment' && noPin !== null && (
          <span id="why-no-pin" className="muted small">
            {noPin}
          </span>
        )}
        {noForget !== null && (
          <span id="why-no-forget" className="muted small">
            {noForget}
          </span>
        )}
      </div>
      {error !== null && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      <section className="card" aria-label="About">
        <h2 className="card-title">About</h2>
        <dl className="facts">
          <dt>Topic</dt>
          <dd>{entry.topic === '' ? 'everywhere' : entry.topic}</dd>
          {day !== '' && (
            <>
              <dt>Day</dt>
              <dd>{day}</dd>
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
            <Source entry={entry} onOpen={onOpen} />
          </dd>
        </dl>
      </section>
      <section className="card" aria-label="What wakes it">
        <h2 className="card-title">What wakes it</h2>
        <Cues cues={entry.cues} />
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
      {asking && (
        <ForgetDialog entry={entry} onClose={() => setAsking(false)} onForgotten={onForgotten} />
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
  if (list.data.state === 'off') {
    return (
      <p>
        The brain is switched off by the setting <span className="mono">SYNAPSE_BRAIN</span>.
      </p>
    )
  }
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
