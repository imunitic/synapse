// What needs a person's attention, put together from what the pages already
// know: the runs, the harnesses and the settings. Each source is read on its
// own, so one that fails does not hide the others. What the vault wants decided
// is shown by the Home cards over its views.

import type { AppConfig, Integration } from '../../shared/transport.ts'
import { waitingFor, type ExecutionSummary } from './executions.ts'
import { HARNESS_NAMES } from './integrations.ts'

// Where an item leads, when the app has a page for it.
export type AttentionTarget =
  | { kind: 'settings'; section: 'general' | 'vault' | 'integrations' }
  | { kind: 'execution'; id: string }
  | { kind: 'note'; path: string }

// One thing on the Home page that waits for the person.
export interface AttentionItem {
  key: string
  // The note's own id, which the page sets apart from its title.
  id: string | null
  label: string
  detail: string | null
  target: AttentionTarget | null
}

// Items of one sort, under their title.
export interface AttentionGroup {
  key: string
  title: string
  items: AttentionItem[]
}

// What a source gave, or why it could not.
export type Source<T> =
  { status: 'loading' } | { status: 'ready'; data: T } | { status: 'failed'; error: string }

// What the items are worked out from.
export interface AttentionInputs {
  config: Source<AppConfig>
  runs: Source<ExecutionSummary[]>
  integrations: Source<Integration[]>
  now: Date
}

// A run older than this is not news.
const RUN_AGE_DAYS = 7
// An interrupted run can be continued, so it is listed for as long as a cleanup of every finished
// run keeps it.
const INTERRUPTED_AGE_DAYS = 30
const MAX_RUNS = 10

function recent(run: ExecutionSummary, now: Date, days: number): boolean {
  if (run.started === null) return false
  const started = Date.parse(run.started)
  return !Number.isNaN(started) && now.getTime() - started <= days * 86_400_000
}

// An interrupted run that a person can go on with. One that another run started is continued with
// that run.
function isInterrupted(run: ExecutionSummary): boolean {
  return run.status === 'interrupted' && run.parent === null
}

function runItem(run: ExecutionSummary): AttentionItem {
  const name = run.pipeline ?? 'A pipeline'
  return {
    key: `run:${run.id}`,
    id: null,
    label: run.status === 'failed' ? `${name} failed` : `${name} was interrupted`,
    detail:
      run.status === 'failed' && run.failure !== null
        ? run.failureStep !== null
          ? `${run.failureStep}: ${run.failure}`
          : run.failure
        : null,
    target: { kind: 'execution', id: run.id },
  }
}

// The things to look at, in the order they are worth looking: a run that waits for a person, then
// runs that were interrupted, then a harness that is broken, then runs that went wrong. What is
// not set up yet is the setup card's, not a fault. A source that failed
// is a problem of its own, and a source still loading says nothing.
export function attentionGroups(inputs: AttentionInputs): AttentionGroup[] {
  const groups: AttentionGroup[] = []

  // A run that waits for a person comes first: nothing else is waiting on someone.
  if (inputs.runs.status === 'ready') {
    const waiting = inputs.runs.data.filter((run) => waitingFor(run) !== null)
    if (waiting.length > 0) {
      groups.push({
        key: 'waiting',
        title: 'Waiting for you',
        items: waiting.map((run) => ({
          key: `waiting:${run.id}`,
          id: null,
          label: `${run.pipeline ?? 'A pipeline'} is waiting for you`,
          detail: waitingFor(run) === '' ? null : waitingFor(run),
          target: { kind: 'execution', id: run.id },
        })),
      })
    }
    const interrupted = inputs.runs.data.filter(
      (run) => isInterrupted(run) && recent(run, inputs.now, INTERRUPTED_AGE_DAYS),
    )
    if (interrupted.length > 0) {
      groups.push({
        key: 'interrupted',
        title: 'Interrupted runs',
        items: interrupted.map((run) => ({
          ...runItem(run),
          detail: run.currentStep === null ? null : `In the step ${run.currentStep}`,
        })),
      })
    }
  }

  const setup: AttentionItem[] = []
  if (inputs.integrations.status === 'ready') {
    for (const item of inputs.integrations.data) {
      if (item.state === 'broken') {
        setup.push({
          key: `harness:${item.harness}`,
          id: null,
          label: `${HARNESS_NAMES[item.harness]} names a hook program that is gone`,
          detail: item.hook,
          target: { kind: 'settings', section: 'integrations' },
        })
      }
    }
  }
  if (setup.length > 0) groups.push({ key: 'harnesses', title: 'Harnesses', items: setup })

  if (inputs.runs.status === 'ready') {
    const wrong = inputs.runs.data.filter(
      (run) =>
        (run.status === 'failed' || run.status === 'interrupted') &&
        !isInterrupted(run) &&
        recent(run, inputs.now, RUN_AGE_DAYS),
    )
    if (wrong.length > 0) {
      const items = wrong.slice(0, MAX_RUNS).map(runItem)
      if (wrong.length > MAX_RUNS) {
        items.push({
          key: 'runs:more',
          id: null,
          label: `and ${wrong.length - MAX_RUNS} more`,
          detail: null,
          target: null,
        })
      }
      groups.push({ key: 'runs', title: 'Runs that went wrong', items })
    }
  }

  return groups
}

// The sources that could not be read, and why.
export function attentionFailures(inputs: AttentionInputs): { source: string; error: string }[] {
  const failed: { source: string; error: string }[] = []
  const named: [string, Source<unknown>][] = [
    ['the runs', inputs.runs],
    ['the harnesses', inputs.integrations],
    ['the settings', inputs.config],
  ]
  for (const [source, state] of named) {
    if (state.status === 'failed') failed.push({ source, error: state.error })
  }
  return failed
}

// Whether every source has answered.
export function isSettled(inputs: AttentionInputs): boolean {
  return [inputs.config, inputs.runs, inputs.integrations].every((s) => s.status !== 'loading')
}

// Whether the notice shows: every source has answered, and there is something to look at or a
// source that could not be read.
export function showsAttention(inputs: AttentionInputs): boolean {
  return (
    isSettled(inputs) &&
    (attentionGroups(inputs).length > 0 || attentionFailures(inputs).length > 0)
  )
}
