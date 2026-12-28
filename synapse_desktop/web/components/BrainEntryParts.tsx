// The parts of the page of one brain entry.

import { useEffect, useId, useRef, useState, type ReactNode } from 'react'
import { whyNoForget, whyNoPin } from '../domain/brain-entry.ts'
import {
  forgetEntry,
  lineOf,
  pinEntry,
  sourceOf,
  type BrainCue,
  type BrainEntry,
} from '../domain/brain.ts'
import { titleOf } from '../domain/notes.ts'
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
  const titleId = useId()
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
    <dialog ref={dialog} className="dialog" aria-labelledby={titleId} onClose={onClose}>
      <form
        onSubmit={(event) => {
          event.preventDefault()
          void forget()
        }}
      >
        <h2 id={titleId} className="card-title">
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

// Pin or Unpin and Forget…, with the reason when one is off, the question before forgetting, and
// what a command that failed said.
export function EntryActions({
  entry,
  onBusy,
  onChanged,
  onForgotten,
}: {
  entry: BrainEntry
  // Told while the question is open or a command runs, when the entry must not be exchanged.
  onBusy?: (busy: boolean) => void
  onChanged: () => void
  onForgotten: () => void
}): ReactNode {
  const noPinId = useId()
  const noForgetId = useId()
  const [asking, setAsking] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [pinning, setPinning] = useState(false)
  const busy = asking || pinning

  // The cleanup also says so when the entry goes away meanwhile, as a forgotten one does.
  useEffect(() => {
    if (!busy || onBusy === undefined) return
    onBusy(true)
    return () => onBusy(false)
  }, [busy, onBusy])

  const noPin = whyNoPin(entry)
  const noForget = whyNoForget(entry)

  // The button is not disabled meanwhile, which would take the focus from it.
  async function togglePin() {
    if (pinning) return
    setPinning(true)
    setError(null)
    try {
      await pinEntry(transport, entry.id, !entry.pinned)
      onChanged()
    } catch (failure) {
      setError(messageOf(failure))
    } finally {
      setPinning(false)
    }
  }

  return (
    <>
      <div className="row">
        {entry.type === 'fragment' && (
          <button
            className="secondary"
            disabled={noPin !== null}
            aria-describedby={noPin === null ? undefined : noPinId}
            onClick={() => void togglePin()}
          >
            {entry.pinned ? 'Unpin' : 'Pin'}
          </button>
        )}
        <button
          className="secondary"
          disabled={noForget !== null}
          aria-describedby={noForget === null ? undefined : noForgetId}
          onClick={() => setAsking(true)}
        >
          Forget…
        </button>
        {entry.type === 'fragment' && noPin !== null && (
          <span id={noPinId} className="muted small">
            {noPin}
          </span>
        )}
        {noForget !== null && (
          <span id={noForgetId} className="muted small">
            {noForget}
          </span>
        )}
      </div>
      {error !== null && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {asking && (
        <ForgetDialog entry={entry} onClose={() => setAsking(false)} onForgotten={onForgotten} />
      )}
    </>
  )
}

// The cues with how often each came up and helped.
export function EntryCues({ cues }: { cues: BrainCue[] }): ReactNode {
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

// Where the entry comes from: the note as a link, or the session with its harness and day.
export function EntrySource({
  entry,
  onOpen,
}: {
  entry: BrainEntry
  onOpen: (page: Page) => void
}): ReactNode {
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
