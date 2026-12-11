import { useCallback, useEffect, useMemo, useState } from 'react'
import type { RunSelection } from '../../shared/transport.ts'
import { listRecordedDefinitions } from '../domain/definitions.ts'
import { sessionsByVisit, type RecordedSession } from '../domain/activity.ts'
import {
  DELETE_ONE_CONFIRM,
  keptReasonText,
  readExecution,
  removeExecutions,
  setRunName,
  waitingFor,
  type ExecutionRecord,
} from '../domain/executions.ts'
import { layoutGraph } from '../domain/graph.ts'
import { progressOf, visitsOf, type StepProgress, type Visit } from '../domain/progress.ts'
import type { PipelineDescription } from '../domain/pipelines.ts'
import { describeRun, type RunGraph as RunDescription } from '../domain/run-graph.ts'
import { visitText } from '../domain/run-activity.ts'
import { canRestart, restartRun } from '../domain/restart.ts'
import { dataFieldsFor } from '../domain/step-data.ts'
import type { VisitOutputRead } from '../domain/visit-outputs.ts'
import { isLiveRun, type Page, type Restart, type TerminalSession } from '../state/state.ts'
import { transport } from '../transport/index.ts'
import { FoldingCard } from '../components/FoldingCard.tsx'
import { SourceCard } from './DefinitionPage.tsx'
import { GraphView } from '../components/GraphView.tsx'
import { JsonTree } from '../components/JsonTree.tsx'
import { MarkdownText } from '../components/MarkdownText.tsx'
import { OutcomeData } from '../components/OutcomeData.tsx'
import { measureGraphText } from '../components/measure-text.ts'
import { TerminalView } from '../components/TerminalView.tsx'
import { StatusBadge } from '../components/StatusBadge.tsx'
import { useLoad, type LoadState } from '../state/useLoad.ts'
import { useVisitOutputs } from '../state/useVisitOutputs.ts'
import { useWatch } from '../state/useWatch.ts'

// What no file shows, such as a run that died, is looked for now and then.
const REFRESH_MS = 10_000

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// The run's title: its name, or its id when it has none. A click turns it into a field that names
// the run on Enter; Escape or leaving the field keeps the name as it was. Without `onRename` the
// title is only shown.
function RunTitle({
  id,
  name,
  onRename,
}: {
  id: string
  name: string | null
  onRename?: (name: string) => void
}) {
  const [draft, setDraft] = useState<string | null>(null)
  if (draft !== null && onRename !== undefined) {
    return (
      <input
        className="page-title"
        aria-label="Name of this run"
        maxLength={120}
        autoFocus
        value={draft}
        onChange={(event) => setDraft(event.target.value)}
        onKeyDown={(event) => {
          if (event.key === 'Enter') {
            setDraft(null)
            onRename(draft)
          } else if (event.key === 'Escape') {
            setDraft(null)
          }
        }}
        onBlur={() => setDraft(null)}
      />
    )
  }
  return (
    <>
      {/* The heading is named by what it shows: without this its name would be its button's. */}
      <h1 className={name === null ? 'page-title mono' : 'page-title'} aria-label={name ?? id}>
        {onRename === undefined ? (
          (name ?? id)
        ) : (
          <button
            aria-label="Rename this run"
            title="Rename this run"
            onClick={() => setDraft(name ?? '')}
          >
            {name ?? id}
          </button>
        )}
      </h1>
      {name !== null && <p className="muted mono small">{id}</p>}
    </>
  )
}

function formatTime(iso: string | null): string {
  if (iso === null) return '—'
  const date = new Date(iso)
  return Number.isNaN(date.getTime()) ? iso : date.toLocaleString()
}

// What a step's box says about the run, in words.
function subtitle(step: StepProgress): string {
  const visits = step.visits > 1 ? ` ×${step.visits}` : ''
  switch (step.state) {
    case 'current':
      return `running${visits}`
    case 'interrupted':
      return `interrupted${visits}`
    case 'failed':
      return `failed${visits}`
    case 'done':
      return `${step.outcome ?? 'done'}${visits}`
    case 'idle':
      return 'not reached'
  }
}

// What one visit reported: its summary and its data, the declared names of which are described. A
// visit that is going on, or that failed, has no outcome and nothing is read for it.
function OutcomeVisit({
  visit,
  status,
  output,
  description,
  open,
  onToggle,
}: {
  visit: Visit
  status: ExecutionRecord['summary']['status']
  output: VisitOutputRead | undefined
  description: PipelineDescription | null
  open: boolean
  onToggle: () => void
}) {
  const finished = visit.outcome !== null
  const said = visitText(visit, status)
  // Empty without a description of the pipeline.
  const fields =
    description === null || visit.outcome === null
      ? []
      : dataFieldsFor(description, visit.step, visit.outcome)
  return (
    <div>
      <div className="trace-row mono">
        <span className="muted">{visit.n}</span>
        <span>{visit.step}</span>
        <span className="muted">{said === 'going on' ? 'running' : said}</span>
        {finished && (
          <button className="link" aria-expanded={open} onClick={onToggle}>
            {open ? 'Hide outcome' : 'Outcome'}
          </button>
        )}
      </div>
      {finished && open && (
        <div className="trace-session">
          {output === undefined ? (
            <p className="muted small">Loading…</p>
          ) : output.status === 'not-recorded' ? (
            <p className="muted small">not recorded</p>
          ) : (
            <>
              <MarkdownText text={output.output.summary} />
              <OutcomeData data={output.output.data} fields={fields} />
              <JsonTree value={output.output.data} />
            </>
          )}
        </div>
      )}
    </div>
  )
}

// The pipeline the run is drawn on, loaded once for the graph and the Outcomes card. A run that
// is going gives its pipeline exactly, and the answer does not change while it runs. Until the
// record is read there is nothing to load, and the load stays pending.
function useRunDescription(
  id: string,
  read: boolean,
  pipeline: string | null,
  going: boolean,
  records?: string,
): LoadState<RunDescription | null> {
  const load = useCallback(
    (): Promise<RunDescription | null> =>
      !read
        ? new Promise<never>(() => {})
        : pipeline === null
          ? Promise.resolve(null)
          : describeRun(transport, id, pipeline, going, records),
    [id, read, pipeline, going, records],
  )
  return useLoad(load).state
}

// What each visit of the run reported, in order. The newest finished visit is open; a row the
// person opened or closed stays so while the page is shown. The pipeline's description, the one
// the graph is drawn on, describes the data fields each visit declares.
function Outcomes({
  id,
  records,
  description,
  visits,
  sessions,
  status,
}: {
  id: string
  records?: string
  description: PipelineDescription | null
  visits: Visit[]
  sessions: RecordedSession[][]
  status: ExecutionRecord['summary']['status']
}) {
  const { outputs, read } = useVisitOutputs(id, visits, sessions, records)
  const [chosen, setChosen] = useState<ReadonlyMap<number, boolean>>(new Map())
  useEffect(() => setChosen(new Map()), [id])
  const newest = visits.findLast((v) => v.outcome !== null)?.n
  return (
    <FoldingCard label="Outcomes" count={String(visits.length)} storageKey="outcomes" openByDefault>
      {visits.length === 0 && <p className="muted">No step has started.</p>}
      <div className="trace">
        {visits.map((visit) => {
          const open = chosen.get(visit.n) ?? visit.n === newest
          return (
            <OutcomeVisit
              key={visit.n}
              visit={visit}
              status={status}
              output={outputs.get(visit.n)}
              description={description}
              open={open}
              onToggle={() => {
                if (!open) read(visit)
                setChosen((before) => new Map(before).set(visit.n, !open))
              }}
            />
          )
        })}
      </div>
    </FoldingCard>
  )
}

// The run on its pipeline: where it has been, which edges it took, where it is.
function RunGraph({
  record,
  state,
}: {
  record: ExecutionRecord
  state: LoadState<RunDescription | null>
}) {
  const pipeline = record.summary.pipeline
  const drawn = state.status === 'ready' && state.data?.ok ? state.data : null
  const progress = useMemo(
    () => (drawn === null ? null : progressOf(drawn.description, record.events, record.summary)),
    [drawn, record],
  )
  const graph = useMemo(
    () =>
      drawn === null || progress === null
        ? null
        : layoutGraph(drawn.description, measureGraphText, progress.arcCounts),
    [drawn, progress],
  )

  if (state.status === 'loading') return <p className="muted">Loading the graph…</p>
  if (state.status === 'failed') return <p role="alert">Could not draw the run: {state.error}</p>
  if (state.data === null) return null
  if (!state.data.ok) {
    return (
      <p className="muted">
        The graph is not drawn: {pipeline} cannot be described now (
        {state.data.problems[0]?.message}
        ).
      </p>
    )
  }
  if (drawn === null || graph === null || progress === null) return null

  const states = Object.fromEntries(Object.entries(progress.steps).map(([k, v]) => [k, v.state]))
  const subtitles = Object.fromEntries(
    Object.entries(progress.steps).map(([k, v]) => [k, subtitle(v)]),
  )
  if (graph.nodes.some((n) => n.isEnd)) {
    states['End'] = progress.endReached ? 'done' : 'idle'
  }

  return (
    <>
      {!drawn.exact && (
        <p className="muted small">
          Drawn on the pipeline as it is now: the record of a run that is over does not keep the
          definition it ran.
        </p>
      )}
      {progress.unknownSteps.length > 0 && (
        <p className="warn-line" role="status">
          The pipeline has changed since this run: {progress.unknownSteps.join(', ')} are no longer
          in it.
        </p>
      )}
      <section className="card graph-card" aria-label="Run graph">
        <GraphView
          graph={graph}
          subtitles={subtitles}
          states={states}
          arcCounts={progress.arcCounts}
          flowCounts={progress.flowCounts}
        />
      </section>
    </>
  )
}

// The definition files the run's record keeps, as they were when it began. A
// record made before it kept them has none, and shows nothing here.
function RecordedFiles({ id, records }: { id: string; records?: string }) {
  const load = useCallback(() => listRecordedDefinitions(transport, id, records), [id, records])
  const { state } = useLoad(load)
  const [open, setOpen] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const { definitions } = state.data
  if (definitions.length === 0) return null
  const files = definitions.map((d) => ({ label: `${d.kind} ${d.name}`, path: d.path }))
  return (
    <section className="card" aria-label="Definitions it ran">
      <h2 className="card-title">Definitions it ran</h2>
      <p className="muted small">The files as they were when the run began.</p>
      <div className="chips">
        {files.map((file) => (
          <button
            key={file.path}
            className="chip mono"
            aria-pressed={open === file.path}
            onClick={() => setOpen(open === file.path ? null : file.path)}
          >
            {file.label}
          </button>
        ))}
      </div>
      {open !== null && <SourceCard path={open} />}
    </section>
  )
}

// One run: where it is on its pipeline, its summary, the steps it went through
// and the events of its record.
export function ExecutionPage({
  id,
  records,
  terminals,
  waiting,
  onStopTerminal,
  onTerminalEnded,
  onTerminalClaimed,
  onTerminalRun,
  onExecutionsRemoved,
  onOpen,
  onStartRun,
  restart,
  onRestartChange,
}: {
  id: string
  // The records folder of the Home card whose run this is; none for a run in the work directory.
  // Rename, Delete and Restart run against the work directory, so a card's run has none of them.
  records?: string
  // The sessions of the terminals, one of which may be an interactive run of this execution.
  terminals: readonly TerminalSession[]
  // What the agent of each interactive run that waits for a person said, by execution.
  waiting: ReadonlyMap<string, string>
  // A session is closed: it ends, and so does the run in it if it is going on.
  onStopTerminal: (session: string) => void
  onTerminalEnded: (session: string, failure?: string) => void
  onTerminalClaimed: (session: string) => void
  onTerminalRun: (session: string, executionId: string) => void
  // Runs whose records were deleted; their pages, this one among them, are closed.
  onExecutionsRemoved: (ids: string[]) => void
  onOpen: (page: Page) => void
  // An interactive run of a pipeline is started in the terminals, with this input.
  onStartRun: (
    pipeline: string,
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
  // Where restarting this run has got to, when it was asked for here or on its row.
  restart: Restart | undefined
  onRestartChange: (restart: Restart | null) => void
}) {
  const terminal = terminals.find((t) => t.kind === 'Pipeline' && t.executionId === id)
  const load = useCallback(() => readExecution(transport, id, records), [id, records])
  const { state, reload } = useLoad(load, REFRESH_MS)
  useWatch('work', reload)
  const described = useRunDescription(
    id,
    state.status === 'ready',
    state.status === 'ready' ? state.data.summary.pipeline : null,
    state.status === 'ready' && state.data.summary.status === 'running',
    records,
  )
  // What went wrong when the run was stopped, renamed, restarted or deleted.
  const [actionError, setActionError] = useState<string | null>(null)
  // Whether the person opened or closed the card of the terminal; until then it is open while the
  // run goes on.
  const [terminalOpen, setTerminalOpen] = useState<boolean | null>(null)

  async function stop() {
    try {
      await transport.stopRun(id)
      setActionError(null)
      reload()
    } catch (error) {
      setActionError(`Could not stop the run: ${String(error)}`)
    }
  }

  async function rename(name: string) {
    try {
      await setRunName(transport, id, name)
      setActionError(null)
      reload()
    } catch (error) {
      setActionError(`Could not rename the run: ${messageOf(error)}`)
    }
  }

  async function startAgain() {
    onRestartChange({ step: 'starting', from: 'page' })
    setActionError(null)
    try {
      const started = await restartRun(transport, localStorage, id, onStartRun)
      onRestartChange(null)
      if (started !== null) onOpen({ kind: 'execution', id: started })
    } catch (error) {
      onRestartChange({ step: 'failed', error: messageOf(error) })
    }
  }

  async function remove() {
    try {
      const result = await removeExecutions(transport, [id])
      if (result.removed.length > 0) {
        onExecutionsRemoved(result.removed)
        return
      }
      const kept = result.kept[0]
      setActionError(
        `Could not delete the run: ${kept === undefined ? 'kept' : keptReasonText(kept.reason)}`,
      )
    } catch (error) {
      setActionError(`Could not delete the run: ${messageOf(error)}`)
    }
  }

  if (state.status === 'loading') return <p className="muted">Loading…</p>
  if (state.status === 'failed') return <p role="alert">Could not read the run: {state.error}</p>

  const record = state.data
  const { summary, events } = record
  const visits = visitsOf(events)
  const sessions = sessionsByVisit(events)
  const terminalLive = terminal !== undefined && isLiveRun(terminal)
  // A run is read before its record is complete, so a live session also counts as going on.
  const open = terminalOpen ?? (terminalLive || summary.status === 'running')
  const waitingText = waitingFor(summary)
  return (
    <div className="page full execution-page">
      <div className="page-head run-head">
        <div>
          <p className="eyebrow">Execution</p>
          <RunTitle
            id={summary.id}
            name={summary.name}
            onRename={records === undefined ? (name) => void rename(name) : undefined}
          />
        </div>
        {terminal !== undefined && terminalLive && (
          <div className="head-actions">
            <button
              className="danger"
              onClick={() => {
                // Ending a run that is going on stops it, so it is asked.
                if (
                  window.confirm(`Stop the run of ${summary.pipeline ?? id}? Its agent is ended.`)
                ) {
                  onStopTerminal(terminal.id)
                }
              }}
            >
              Stop run
            </button>
          </div>
        )}
        {summary.status === 'running' && terminal === undefined && (
          <div className="head-actions">
            <button className="danger" onClick={() => void stop()}>
              Stop run
            </button>
            <span className="muted small">Only for runs started from this app.</span>
          </div>
        )}
        {summary.status !== 'running' && !terminalLive && (
          <div className="head-actions">
            {records === undefined && canRestart(summary.status, terminalLive) && (
              <button
                className="secondary"
                disabled={restart?.step === 'starting'}
                onClick={() => void startAgain()}
              >
                Restart
              </button>
            )}
            {records === undefined && (
              <button
                className="danger"
                onClick={() => {
                  if (window.confirm(DELETE_ONE_CONFIRM)) void remove()
                }}
              >
                Delete
              </button>
            )}
          </div>
        )}
      </div>
      {actionError !== null && (
        <p className="error" role="alert">
          {actionError}
        </p>
      )}
      {restart?.step === 'failed' && (
        <p className="error" role="alert">
          Could not restart the run: {restart.error}
        </p>
      )}
      {/* A run with its terminal open says it there, in the view of the terminal. */}
      {waitingText !== null && (terminal === undefined || !open) && (
        <p className="attention-banner" role="status">
          <strong>Waiting for you.</strong>
          {waitingText !== '' && <span> {waitingText}</span>}
        </p>
      )}
      <div className="row">
        <StatusBadge status={summary.status} />
        <span>{summary.pipeline ?? 'unknown pipeline'}</span>
      </div>
      {summary.failure !== null && (
        <div className="alert" role="alert">
          {summary.failure}
        </div>
      )}
      <RunGraph record={record} state={described} />
      {terminal !== undefined && (
        <section className="card terminal-card" aria-label="Terminal">
          <div className="terminal-card-head">
            <h2 className="card-title">Terminal</h2>
            <button
              className="secondary"
              aria-expanded={open}
              onClick={() => setTerminalOpen(!open)}
            >
              {open ? 'Hide terminal' : 'Show terminal'}
            </button>
          </div>
          {/* Hidden, the view stays mounted, so that the session stays attached. */}
          <TerminalView
            session={terminal}
            visible={open}
            onClose={() => onStopTerminal(terminal.id)}
            onEnded={(failure) => onTerminalEnded(terminal.id, failure)}
            onClaimed={() => onTerminalClaimed(terminal.id)}
            onRun={(executionId) => onTerminalRun(terminal.id, executionId)}
            waitingFor={waiting.get(id) ?? null}
          />
        </section>
      )}
      <section className="card" aria-label="Summary">
        <h2 className="card-title">Summary</h2>
        <dl className="facts">
          <dt>Started</dt>
          <dd>{formatTime(summary.started)}</dd>
          <dt>Ended</dt>
          <dd>{formatTime(summary.ended)}</dd>
          <dt>Current step</dt>
          <dd className="mono">{summary.currentStep ?? '—'}</dd>
          <dt>Steps run</dt>
          <dd>{summary.stepsRun ?? '—'}</dd>
        </dl>
      </section>
      <RecordedFiles id={id} records={records} />
      <Outcomes
        id={id}
        records={records}
        description={
          described.status === 'ready' && described.data?.ok === true
            ? described.data.description
            : null
        }
        visits={visits}
        sessions={sessions}
        status={summary.status}
      />
      <FoldingCard
        label="Events"
        count={String(events.length)}
        storageKey="events"
        openByDefault={false}
      >
        {events.length === 0 && <p className="muted">No events recorded.</p>}
        <div className="events mono">
          {events.map((event) => (
            <div key={event.sequence} className="event">
              <span className="muted">{event.sequence}</span>
              <span>{event.kind}</span>
              <span className="muted">{event.step ?? ''}</span>
              <span className="muted">
                {event.detail === null || event.detail === undefined
                  ? ''
                  : JSON.stringify(event.detail)}
              </span>
            </div>
          ))}
        </div>
      </FoldingCard>
    </div>
  )
}
