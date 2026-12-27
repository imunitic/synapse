// The Activity tab of the Changes sidebar for a run: its visits to steps as sections that fold,
// each with what the agent did in its sessions. The visit that is going on starts open, is read
// again while it runs and stays at the bottom unless the person has scrolled up; the others are
// read when they are opened.

import { useCallback, useEffect, useRef, useState } from 'react'
import { ActivityBody } from '../components/ActivityView.tsx'
import { AnswerBox } from '../components/AnswerBox.tsx'
import { ChevronIcon } from '../components/icons.tsx'
import { readRecordedSession } from '../domain/activity.ts'
import { readExecution, waitOf } from '../domain/executions.ts'
import { childLine } from '../domain/child-runs.ts'
import { childRunsOf, visitsOf, type ChildRun } from '../domain/progress.ts'
import { runVisits, type RunVisit } from '../domain/run-activity.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

// What is going on in a run is read again this often: a folder watch cannot be relied on for the
// record or for a transcript that grows through a handle the writer keeps open.
const REFRESH_MS = 2000

// One session's transcript, read when shown and again while the visit runs.
function SessionActivity({
  path,
  running,
  onShowChange,
  onGrew,
}: {
  path: string
  running: boolean
  onShowChange: (path: string) => void
  // Called after the activity shown has changed, so that the tab can keep to the bottom.
  onGrew: () => void
}) {
  const load = useCallback(
    () => transport.readText(path).then((text) => readRecordedSession(text)),
    [path],
  )
  // The transcript is read once more when the visit ends: the record then has the whole of it.
  const { state } = useLoad(load, running ? REFRESH_MS : undefined, running ? 1 : 0)
  useEffect(onGrew, [state, onGrew])
  if (state.status === 'loading') return <p className="muted small">Loading the session…</p>
  if (state.status === 'failed') {
    // A transcript is written once the session has started, which can be a moment after.
    return (
      <p className="muted small">
        {running
          ? 'Nothing has been said yet.'
          : `The transcript could not be read: ${state.error}`}
      </p>
    )
  }
  return (
    <ActivityBody
      activity={state.data}
      onShowChange={onShowChange}
      empty="Nothing has been said in this session yet."
    />
  )
}

function VisitSection({
  visit,
  child,
  onShowChange,
  onGrew,
  onOpenRun,
}: {
  visit: RunVisit
  // The child run a pipeline step started in this visit, the last one when it retried.
  child: ChildRun | undefined
  onShowChange: (path: string) => void
  onGrew: () => void
  onOpenRun: (executionId: string) => void
}) {
  // Whether the person opened or folded the section; until then it is open once the visit has been
  // going on while it shows, which a visit that was over is again when its run is continued.
  const [chosen, setChosen] = useState<boolean | null>(null)
  const [ran, setRan] = useState(visit.running)
  if (visit.running && !ran) setRan(true)
  const open = chosen ?? ran
  const written = visit.sessions.filter(
    (s): s is RunVisit['sessions'][number] & { transcript: string } => s.transcript !== null,
  )
  return (
    <section className="run-visit" aria-label={`${visit.step} ${visit.n}`}>
      <h3 className="run-visit-title">
        <button
          type="button"
          className="run-visit-fold"
          aria-expanded={open}
          onClick={() => setChosen(!open)}
        >
          <ChevronIcon open={open} />
          <strong>{visit.step}</strong>
          {visit.repeated && <span className="muted"> · pass {visit.pass}</span>}
          <span className="muted small">
            {' '}
            {visit.outcome === 'going on' ? 'running' : visit.outcome}
          </span>
        </button>
      </h3>
      {/* While the child runs, the step has no session of its own yet; once it has ended, the
          step's session follows the line that says how it ended. */}
      {open && child !== undefined && (
        <p className="small run-visit-child">
          <button type="button" className="link" onClick={() => onOpenRun(child.child)}>
            {child.ended === null
              ? `Running ${child.pipeline}`
              : `Ran ${child.pipeline} · ${childLine(child, null)}`}
          </button>
        </p>
      )}
      {open && written.length === 0 && (child === undefined || child.ended !== null) && (
        <p className="muted small">
          {visit.sessions.length === 0 ? 'No session ran in this visit.' : 'no transcript'}
        </p>
      )}
      {open &&
        written.map((session) => (
          <div key={session.transcript} className="run-visit-session">
            {visit.sessions.length > 1 && (
              <p className="muted small">
                Try {session.attempt}:{' '}
                {session.succeeded === null
                  ? 'running'
                  : session.succeeded
                    ? 'ended well'
                    : 'failed'}
              </p>
            )}
            <SessionActivity
              path={session.transcript}
              running={visit.running}
              onShowChange={onShowChange}
              onGrew={onGrew}
            />
          </div>
        ))}
    </section>
  )
}

// The Activity tab of a run: what the agent did in each step visit.
export function RunActivityTab({
  executionId,
  records,
  onShowChange,
  onOpenRun,
  onOpenInTerminal,
}: {
  executionId: string
  // The records folder of the Home card whose run it is.
  records?: string
  // A file named in an activity is to be shown among the run's changes.
  onShowChange: (path: string) => void
  // A child run is to be opened on its page.
  onOpenRun: (executionId: string) => void
  // The waiting session of the run is to be opened in a terminal, on the run's page.
  onOpenInTerminal: (executionId: string, title: string) => void
}) {
  // Whether the last read of the record showed the run going on: only then is it read again every
  // REFRESH_MS.
  const [going, setGoing] = useState(false)
  const loadRecord = useCallback(
    () =>
      readExecution(transport, executionId, records).then((record) => {
        setGoing(record.summary.status === 'running')
        return { id: executionId, record }
      }),
    [executionId, records],
  )
  const { state, reload } = useLoad(loadRecord, going ? REFRESH_MS : undefined)
  // A run that is over may be continued, which its record tells.
  useWatch('work', reload)
  const body = useRef<HTMLDivElement>(null)
  // Whether the person is at the bottom, which is where the running visit grows.
  const atBottom = useRef(true)
  const onGrew = useCallback(() => {
    const element = body.current
    if (element !== null && atBottom.current) element.scrollTop = element.scrollHeight
  }, [])

  if (state.status === 'loading') return <p className="panel-empty">Reading the run…</p>
  if (state.status === 'failed') {
    return (
      <p className="panel-empty" role="alert">
        {state.error}
      </p>
    )
  }
  const { record } = state.data
  const visits = runVisits(record.events, record.summary)
  const children = childRunsOf(record.events)
  // The child run of each visit, by the visit's number.
  const childOf = new Map(
    visitsOf(record.events).flatMap((v) => {
      const child = children.findLast((c) => c.child === v.child)
      return child === undefined ? [] : [[v.n, child] as const]
    }),
  )
  const wait = waitOf(record.summary)
  return (
    <>
      <div
        ref={body}
        className="activity-tab-body"
        aria-label="Activity"
        onScroll={(event) => {
          const e = event.currentTarget
          atBottom.current = e.scrollHeight - e.scrollTop - e.clientHeight < 24
        }}
      >
        {visits.length === 0 ? (
          <p className="muted small">No step has started in this run.</p>
        ) : (
          visits.map((visit) => (
            <VisitSection
              key={`${executionId}:${visit.n}`}
              visit={visit}
              child={childOf.get(visit.n)}
              onShowChange={onShowChange}
              onGrew={onGrew}
              onOpenRun={onOpenRun}
            />
          ))
        )}
      </div>
      {wait !== null && (
        <AnswerBox
          key={`${record.summary.attention?.since ?? ''}`}
          executionId={executionId}
          wait={wait}
          onOpenInTerminal={() =>
            onOpenInTerminal(executionId, record.summary.pipeline ?? executionId)
          }
        />
      )}
    </>
  )
}
