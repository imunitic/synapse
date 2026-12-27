// The page of one run.

import { useCallback, useEffect, useMemo, useState } from 'react'
import type { RunSelection } from '../../shared/transport.ts'
import { listRecordedDefinitions } from '../domain/definitions.ts'
import { sessionsByVisit, type RecordedSession } from '../domain/activity.ts'
import {
  DELETE_ONE_CONFIRM,
  keptReasonText,
  quotaWaitText,
  readExecution,
  removeExecutions,
  setRunName,
  waitingFor,
  waitOf,
  type ExecutionRecord,
} from '../domain/executions.ts'
import {
  childOutcomeLine,
  childSubtitle,
  lastChildByStep,
  partOfLine,
  terminalFor,
} from '../domain/child-runs.ts'
import type { ExecutionSummary } from '../domain/executions.ts'
import { layoutGraph } from '../domain/graph.ts'
import {
  childRunsOf,
  progressOf,
  visitsOf,
  type ChildRun,
  type StepProgress,
  type Visit,
} from '../domain/progress.ts'
import type { PipelineDescription } from '../domain/pipelines.ts'
import { describeRun, type RunGraph as RunDescription } from '../domain/run-graph.ts'
import { visitText } from '../domain/run-activity.ts'
import { canContinue, canRestart, restartRun } from '../domain/restart.ts'
import { dataFieldsFor } from '../domain/step-data.ts'
import { questionsOf, type RunQuestion } from '../domain/run-questions.ts'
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
import { useChildRuns } from '../state/useChildRuns.ts'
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

// How a run is named in a line about it: its name, or its id.
function runName(id: string, summary: ExecutionSummary | undefined): string {
  return summary?.name ?? id
}

function formatTime(iso: string | null): string {
  if (iso === null) return '—'
  const date = new Date(iso)
  return Number.isNaN(date.getTime()) ? iso : date.toLocaleString()
}

// What a step's box says about the run, in words. A run that is held has not started its current
// step yet.
function subtitle(step: StepProgress, held: boolean): string {
  const visits = step.visits > 1 ? ` ×${step.visits}` : ''
  switch (step.state) {
    case 'current':
      return held ? 'paused' : `running${visits}`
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
// visit that is going on, or that failed, has no outcome and nothing is read for it; a failure a
// handler caught is shown with the handler that caught it.
function OutcomeVisit({
  visit,
  child,
  childSummary,
  onOpenRun,
  status,
  output,
  description,
  open,
  onToggle,
}: {
  visit: Visit
  // The child run a pipeline step started in this visit, and its summary once read.
  child: ChildRun | undefined
  childSummary: ExecutionSummary | undefined
  onOpenRun: (executionId: string) => void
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
      {visit.failure !== null && (
        <p className="small">
          <span className="mono">
            {visit.failure.kind}: {visit.failure.message}
          </span>{' '}
          <span className="muted">caught by {visit.failure.handler}</span>
        </p>
      )}
      {child !== undefined && (
        <p className="small">
          <button className="link" onClick={() => onOpenRun(child.child)}>
            {childOutcomeLine(child, runName(child.child, childSummary))}
          </button>
        </p>
      )}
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
  children,
  childSummaries,
  onOpenRun,
}: {
  id: string
  records?: string
  description: PipelineDescription | null
  visits: Visit[]
  sessions: RecordedSession[][]
  status: ExecutionRecord['summary']['status']
  children: readonly ChildRun[]
  childSummaries: ReadonlyMap<string, ExecutionSummary>
  onOpenRun: (executionId: string) => void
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
          const child =
            visit.child === null ? undefined : children.findLast((c) => c.child === visit.child)
          return (
            <OutcomeVisit
              key={visit.n}
              visit={visit}
              child={child}
              childSummary={child === undefined ? undefined : childSummaries.get(child.child)}
              onOpenRun={onOpenRun}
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

// What `take` did, for each kind of question; a step's own question cannot be answered with it.
const TAKEN: Record<RunQuestion['kind'], string> = {
  question: 'Answered',
  edge: 'Took the edge',
  command: 'Waited longer',
  steps: 'Allowed more steps',
}

// What one question was answered, in words; a text is shown as it was given.
function answerText(question: RunQuestion, waiting: boolean): string {
  switch (question.answer?.kind) {
    case 'text':
      return question.answer.text
    case 'take':
      return TAKEN[question.kind]
    case 'yes':
      return 'Yes'
    case 'no':
      return 'No'
    case 'terminal':
      return 'Answered in the terminal'
    case 'withdrawn':
      return 'No longer needed'
    case undefined:
      return waiting ? 'No answer yet' : 'Not answered'
  }
}

// What the run asked, each question with its answer. An answer that was given for the person is
// marked with the name of who gave it. A run that asked nothing shows nothing here.
function Questions({
  questions,
  waiting,
}: {
  questions: readonly RunQuestion[]
  // Whether the run waits for an answer to its last question.
  waiting: boolean
}) {
  if (questions.length === 0) return null
  return (
    <FoldingCard
      label="Questions"
      count={String(questions.length)}
      storageKey="questions"
      openByDefault
    >
      <ol className="run-questions">
        {questions.map((question, index) => (
          <li key={question.sequence}>
            <p className="muted small mono">{question.step}</p>
            <p className="review-text">{question.text}</p>
            <div className="run-answer">
              {question.by !== null && (
                <span className="badge" data-status="by-agent">
                  answered by {question.by}
                </span>
              )}
              <p className={question.answer?.kind === 'text' ? 'review-text' : 'review-text muted'}>
                {answerText(question, waiting && index === questions.length - 1)}
              </p>
            </div>
          </li>
        ))}
      </ol>
    </FoldingCard>
  )
}

// The run on its pipeline: where it has been, which edges it took, where it is.
function RunGraph({
  record,
  state,
  childByStep,
  childSummaries,
  onOpenRun,
}: {
  record: ExecutionRecord
  state: LoadState<RunDescription | null>
  // The child run each pipeline step started last, and the summaries of the child runs read.
  childByStep: Record<string, ChildRun>
  childSummaries: ReadonlyMap<string, ExecutionSummary>
  onOpenRun: (executionId: string) => void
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
        : layoutGraph(drawn.description, measureGraphText, progress.arcCounts, progress.caughtBy),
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
  // A pipeline step that has started a child run says where the child is, and links to it.
  const subtitles = Object.fromEntries(
    Object.entries(progress.steps).map(([k, v]) => {
      const child = childByStep[k]
      return [
        k,
        child === undefined || (record.pause === 'held' && v.state === 'current')
          ? subtitle(v, record.pause === 'held')
          : childSubtitle(child, childSummaries.get(child.child) ?? null),
      ]
    }),
  )
  const subtitleLinks = Object.fromEntries(
    Object.entries(childByStep).map(([step, child]) => [step, child.child]),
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
          subtitleLinks={subtitleLinks}
          onSubtitleSelect={onOpenRun}
          states={states}
          arcCounts={progress.arcCounts}
          flowCounts={progress.flowCounts}
          caughtBy={progress.caughtBy}
        />
      </section>
    </>
  )
}

// The definition files the run's record keeps, as they were when it began, and those of each child
// run its pipeline steps started, as they were when that child began. A record made before it kept
// them has none, and shows nothing here.
function RecordedFiles({
  id,
  records,
  childIds,
}: {
  id: string
  records?: string
  childIds: readonly string[]
}) {
  const childKey = childIds.join(' ')
  const load = useCallback(async () => {
    const own = await listRecordedDefinitions(transport, id, records)
    const children = await Promise.all(
      childKey === ''
        ? []
        : childKey.split(' ').map((child) => listRecordedDefinitions(transport, child, records)),
    )
    return { own: own.definitions, children: children.map((c) => c.definitions) }
  }, [id, records, childKey])
  const { state } = useLoad(load)
  const [open, setOpen] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const files = state.data.own.map((d) => ({ label: `${d.kind} ${d.name}`, path: d.path }))
  const shown = new Set(files.map((f) => f.label))
  for (const definitions of state.data.children) {
    for (const d of definitions) {
      const label = `${d.kind} ${d.name}`
      if (shown.has(label)) continue
      shown.add(label)
      files.push({ label: `${label} · child run`, path: d.path })
    }
  }
  if (files.length === 0) return null
  return (
    <section className="card" aria-label="Definitions it ran">
      <h2 className="card-title">Definitions it ran</h2>
      <p className="muted small">
        The files as they were when the run began or was last continued, and a child run's likewise.
      </p>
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
  onAttachTerminal,
  onReturnTerminal,
  onExecutionsRemoved,
  onOpen,
  onStartRun,
  restart,
  onRestartChange,
}: {
  id: string
  // The records folder of the Home card whose run this is; none for a run in the work directory.
  // Rename, Delete, Restart and Continue run against the work directory, so a card's run has none of
  // them.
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
  // The page of a child run takes the terminal of the run it runs in, or gives it back.
  onAttachTerminal: (session: string, executionId: string) => void
  onReturnTerminal: (session: string) => void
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
  // What went wrong when the run was stopped, paused, resumed, continued, renamed or deleted.
  const [actionError, setActionError] = useState<string | null>(null)
  const [continuing, setContinuing] = useState(false)
  // Whether the person opened or closed the card of the terminal; until then it is open while the
  // run goes on.
  const [terminalOpen, setTerminalOpen] = useState<boolean | null>(null)
  const readEvents = state.status === 'ready' ? state.data.events : null
  const children = useMemo(() => (readEvents === null ? [] : childRunsOf(readEvents)), [readEvents])
  // A child that cannot be read is read again only until the parent records it as ended.
  const childSummaries = useChildRuns(
    useMemo(() => [...new Set(children.map((c) => c.child))], [children]),
    records,
    useMemo(() => children.filter((c) => c.ended === null).map((c) => c.child), [children]),
  )
  // The runs up the line from this one, when it is a child run: read for the name of its parent
  // and to find the terminal of the interactive run it runs in.
  const ownSummary = state.status === 'ready' ? state.data.summary : null
  const [ancestorIds, setAncestorIds] = useState<readonly string[]>([])
  // A run up the line recorded before this one started, so one that cannot be read is not waited for.
  const ancestors = useChildRuns(ancestorIds, records, [])
  useEffect(() => {
    const line: string[] = []
    let up = ownSummary?.parent ?? null
    while (up !== null && up.execution !== id && !line.includes(up.execution)) {
      line.push(up.execution)
      up = ancestors.get(up.execution)?.parent ?? null
    }
    setAncestorIds((now) => (now.join(',') === line.join(',') ? now : line))
  }, [id, ownSummary, ancestors])
  // The session of the terminal this run runs in: its own, or that of the run up the line that
  // was started in a terminal. Its view is on the page of its holder, one page at a time.
  const session = terminalFor(
    terminals,
    id,
    ownSummary === null ? ancestors : new Map([...ancestors, [id, ownSummary]]),
  )
  // The session when this run started it.
  const terminal = session?.executionId === id ? session : undefined
  const holder = session === undefined ? null : (session.holder ?? session.executionId ?? null)
  const holds = session !== undefined && holder === id
  const heldRuns = useChildRuns(holder === null || holder === id ? [] : [holder], records)
  const held = holder === null ? undefined : holder === id ? ownSummary : heldRuns.get(holder)
  // The terminal goes back to the run that started it once the run that took it has ended.
  const heldStatus = held?.status
  useEffect(() => {
    if (session === undefined || session.holder === undefined || !isLiveRun(session)) return
    if (heldStatus !== undefined && heldStatus !== 'running') onReturnTerminal(session.id)
  }, [session, heldStatus, onReturnTerminal])
  const openRun = (executionId: string) =>
    onOpen({ kind: 'execution', id: executionId, ...(records === undefined ? {} : { records }) })

  async function stop() {
    try {
      await transport.stopRun(id)
      setActionError(null)
      reload()
    } catch (error) {
      setActionError(`Could not stop the run: ${String(error)}`)
    }
  }

  async function setPaused(paused: boolean) {
    try {
      await (paused ? transport.pauseRun(id) : transport.resumeRun(id))
      setActionError(null)
    } catch (error) {
      setActionError(`Could not ${paused ? 'pause' : 'resume'} the run: ${messageOf(error)}`)
    }
    // Also after an error: the run may have been paused, resumed or ended elsewhere.
    reload()
  }

  async function goOn() {
    setContinuing(true)
    setActionError(null)
    try {
      await transport.continueRun(id)
      // The run goes on without a terminal, so the one it ended in is not its any more.
      const left = terminal ?? (holds ? session : undefined)
      if (left !== undefined) onStopTerminal(left.id)
    } catch (error) {
      setActionError(`Could not continue the run: ${messageOf(error)}`)
    }
    setContinuing(false)
    // Also after an error: the run may have been continued elsewhere.
    reload()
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
  const { summary, events, pause } = record
  const visits = visitsOf(events)
  const childByStep = lastChildByStep(visits, children)
  // The child run a failed step started last, named with the failure.
  const failedChild = summary.failureStep === null ? undefined : childByStep[summary.failureStep]
  const sessions = sessionsByVisit(events)
  const terminalLive = terminal !== undefined && isLiveRun(terminal)
  const sessionLive = session !== undefined && isLiveRun(session)
  // A run is read before its record is complete, so a live session also counts as going on.
  const open = terminalOpen ?? (terminalLive || summary.status === 'running')
  const waitingText = waitingFor(summary)
  // A run asked to pause during the wait says that instead.
  const quotaText = pause === null ? quotaWaitText(summary, new Date()) : null
  // The run whose page has the terminal, when it is not this one, and what it waits for.
  const heldElsewhere = session !== undefined && holder !== null && !holds ? holder : null
  const heldLabel =
    heldElsewhere === null
      ? ''
      : runName(
          heldElsewhere,
          heldElsewhere === session?.executionId
            ? ancestors.get(heldElsewhere)
            : (held ?? undefined),
        )
  const heldWaiting =
    heldElsewhere === null || held === undefined || held === null ? null : waitingFor(held)
  // The run's command finds it in the work directory only, so a card's run has no button.
  // A run that waits for a quota can be paused, and resumed to try at once.
  const pauseButtons = summary.status === 'running' && records === undefined && (
    <>
      {pause === null && (
        <button className="secondary" onClick={() => void setPaused(true)}>
          Pause
        </button>
      )}
      {(pause !== null || quotaText !== null) && (
        <button className="secondary" onClick={() => void setPaused(false)}>
          Resume
        </button>
      )}
    </>
  )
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
          {summary.parent !== null && (
            <p className="small">
              <button className="link" onClick={() => openRun(summary.parent!.execution)}>
                {partOfLine(
                  summary.parent,
                  runName(summary.parent.execution, ancestors.get(summary.parent.execution)),
                )}
              </button>
            </p>
          )}
        </div>
        {terminal !== undefined && terminalLive && (
          <div className="head-actions">
            {pauseButtons}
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
            {pauseButtons}
            <button className="danger" onClick={() => void stop()}>
              Stop run
            </button>
            {session === undefined && (
              <span className="muted small">Only for runs started from this app.</span>
            )}
          </div>
        )}
        {summary.status !== 'running' && !terminalLive && (
          <div className="head-actions">
            {records === undefined && canContinue(summary.status, sessionLive) && (
              <button className="secondary" disabled={continuing} onClick={() => void goOn()}>
                Continue
              </button>
            )}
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
      {waitingText !== null && (!holds || !open) && (
        <p className="attention-banner" role="status">
          <strong>Waiting for you.</strong>
          {waitingText !== '' && <span> {waitingText}</span>}
          {/* A run without a terminal is answered in the box under its activity. */}
          {waitOf(summary) !== null && <span> Answer it under the run's Activity.</span>}
        </p>
      )}
      {/* The run that has the terminal waits, on its own page. */}
      {heldWaiting !== null && heldElsewhere !== null && (
        <p className="attention-banner" role="status">
          <strong>Waiting for you.</strong>{' '}
          <button className="link" onClick={() => openRun(heldElsewhere)}>
            Open {heldLabel}
          </button>
        </p>
      )}
      <div className="row">
        {pause === 'held' ? (
          <span className="badge" data-status="paused">
            paused
          </span>
        ) : (
          <StatusBadge status={summary.status} />
        )}
        <span>{summary.pipeline ?? 'unknown pipeline'}</span>
        {pause !== null && (
          <span className="muted" role="status">
            {pause === 'held' ? 'Paused before' : 'Pausing after'} the step{' '}
            {summary.currentStep ?? '—'}
          </span>
        )}
        {quotaText !== null && (
          <span className="muted" role="status">
            {quotaText}
          </span>
        )}
      </div>
      {summary.failure !== null && (
        <div className="alert" role="alert">
          {summary.failure}
          {failedChild !== undefined && (
            <>
              {' '}
              <button className="link" onClick={() => openRun(failedChild.child)}>
                Open the child run{' '}
                {runName(failedChild.child, childSummaries.get(failedChild.child))}
              </button>
            </>
          )}
        </div>
      )}
      <RunGraph
        record={record}
        state={described}
        childByStep={childByStep}
        childSummaries={childSummaries}
        onOpenRun={openRun}
      />
      {session !== undefined && (
        <section className="card terminal-card" aria-label="Terminal">
          <div className="terminal-card-head">
            <h2 className="card-title">Terminal</h2>
            {holds && (
              <button
                className="secondary"
                aria-expanded={open}
                onClick={() => setTerminalOpen(!open)}
              >
                {open ? 'Hide terminal' : 'Show terminal'}
              </button>
            )}
            {/* A child run's page takes the terminal from the run that started it. */}
            {!holds && heldElsewhere === session.executionId && isLiveRun(session) && (
              <button className="secondary" onClick={() => onAttachTerminal(session.id, id)}>
                Attach terminal
              </button>
            )}
          </div>
          {/* Hidden, the view stays mounted, so that the session stays attached. A child run's
            page attaches to the session, and the host shows what came before. */}
          {holds && (
            <TerminalView
              session={terminal ?? { ...session, attach: true }}
              visible={open}
              onClose={() => onStopTerminal(session.id)}
              onEnded={(failure) => onTerminalEnded(session.id, failure)}
              onClaimed={() => onTerminalClaimed(session.id)}
              onRun={(executionId) => onTerminalRun(session.id, executionId)}
              waitingFor={waiting.get(id) ?? null}
            />
          )}
          {heldElsewhere !== null && heldElsewhere !== session.executionId && (
            <p className="row">
              <span>The terminal is with the child run {heldLabel}</span>
              <button className="secondary" onClick={() => openRun(heldElsewhere)}>
                Open
              </button>
              <button className="secondary" onClick={() => onAttachTerminal(session.id, id)}>
                Bring back
              </button>
            </p>
          )}
          {heldElsewhere !== null && heldElsewhere === session.executionId && (
            <p className="muted">
              The terminal is on the page of{' '}
              <button className="link" onClick={() => openRun(heldElsewhere)}>
                {heldLabel}
              </button>
            </p>
          )}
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
          <dt>Steps finished</dt>
          <dd>{summary.stepsRun ?? '—'}</dd>
        </dl>
      </section>
      <Questions
        questions={questionsOf(events, summary.interactive)}
        waiting={waitingText !== null}
      />
      <RecordedFiles id={id} records={records} childIds={children.map((c) => c.child)} />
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
        children={children}
        childSummaries={childSummaries}
        onOpenRun={openRun}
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
