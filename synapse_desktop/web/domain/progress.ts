// How far a run has got through its pipeline, from its events and its state:
// which steps it has been in, which edges it has taken and where it is now.

import { z } from 'zod'
import type { ExecutionSummary, RunEvent } from './executions.ts'
import type { PipelineDescription } from './pipelines.ts'

// How a step stands in a run.
export type StepState = 'idle' | 'current' | 'interrupted' | 'done' | 'failed'

// The progress of one step.
export interface StepProgress {
  state: StepState
  // How many times the run has been in the step.
  visits: number
  // The outcome of the last visit that ended.
  outcome: string | null
}

// How far a run has come through its pipeline.
export interface Progress {
  steps: Record<string, StepProgress>
  // How many times each edge was taken, by the edge's index.
  arcCounts: Record<number, number>
  // How many times control passed from a step to the next declared one with no
  // edge taken, by the position of the step it left.
  flowCounts: number[]
  // The run ended at End, or after the last step.
  endReached: boolean
  // Steps the events name that the pipeline does not have: the definition has
  // changed since the run.
  unknownSteps: string[]
  // The handler step that caught each step's last caught failure, by the step that failed.
  caughtBy: Record<string, string>
}

const finishedSchema = z.object({ outcome: z.string(), next: z.string() })

// A step failed and the run went to a handler step instead of failing.
const caughtSchema = z.object({ kind: z.string(), message: z.string(), handler: z.string() })

// The events without each `step.started` with which a continued run starts the step it was in over:
// that is a further try of the visit the run was in, not another visit. A visit that ended, or whose
// failure a handler caught, is over, so a step started after it is a visit of its own.
export function withoutContinuedStarts(events: readonly RunEvent[]): RunEvent[] {
  // The step of the visit that is not over, and whether the run was continued since it began.
  let open: string | null = null
  let continued = false
  return events.filter((event) => {
    if (event.kind === 'run.continued') continued = true
    else if (event.kind === 'step.finished' || event.kind === 'failure.caught') open = null
    else if (event.kind === 'step.started') {
      const again = continued && event.step === open
      open = event.step
      continued = false
      return !again
    }
    return true
  })
}

type Summary = Pick<ExecutionSummary, 'status' | 'currentStep' | 'failureStep' | 'fired'>

// Works out the progress from the run's events.
export function progressOf(
  description: PipelineDescription,
  events: readonly RunEvent[],
  summary: Summary,
): Progress {
  const names = description.steps.map((s) => s.name)
  const steps: Record<string, StepProgress> = Object.fromEntries(
    names.map((name) => [name, { state: 'idle', visits: 0, outcome: null }]),
  )
  const unknown = new Set<string>()
  // How many times control went from one step to another, by `from>to`.
  const passed = new Map<string, number>()
  const caughtBy: Record<string, string> = {}
  let endByEdge = false

  for (const event of withoutContinuedStarts(events)) {
    if (event.step === null) continue
    const step = steps[event.step]
    if (step === undefined) {
      unknown.add(event.step)
      continue
    }
    if (event.kind === 'step.started') step.visits += 1
    if (event.kind === 'failure.caught') {
      const caught = caughtSchema.safeParse(event.detail)
      if (caught.success) caughtBy[event.step] = caught.data.handler
    }
    if (event.kind === 'step.finished') {
      const finished = finishedSchema.safeParse(event.detail)
      if (!finished.success) continue
      step.outcome = finished.data.outcome
      // A later visit that finished recovered the step from the failure a handler caught.
      delete caughtBy[event.step]
      const key = `${event.step}>${finished.data.next}`
      passed.set(key, (passed.get(key) ?? 0) + 1)
      if (finished.data.next === 'End') endByEdge = true
    }
  }

  const arcCounts: Record<number, number> = {}
  for (const edge of description.edges) arcCounts[edge.index] = summary.fired[edge.index] ?? 0

  // Control passes to the next declared step either by an edge that leads
  // there or by falling through; the transitions that no edge counts are the latter.
  const flowCounts = names.map((name, i) => {
    const next = names[i + 1]
    if (next === undefined) return 0
    const byEdges = description.edges
      .filter((e) => e.from === name && e.to === next)
      .reduce((sum, e) => sum + (arcCounts[e.index] ?? 0), 0)
    return Math.max(0, (passed.get(`${name}>${next}`) ?? 0) - byEdges)
  })

  const here = summary.currentStep
  const live = summary.status === 'running' || summary.status === 'interrupted'
  for (const [name, step] of Object.entries(steps)) {
    if (summary.status === 'failed' && summary.failureStep === name) step.state = 'failed'
    else if (live && here === name)
      step.state = summary.status === 'running' ? 'current' : 'interrupted'
    else if (caughtBy[name] !== undefined) step.state = 'failed'
    else if (step.visits > 0) step.state = 'done'
  }

  const last = names[names.length - 1]
  const fellOff =
    summary.status === 'completed' &&
    last !== undefined &&
    (steps[last]?.visits ?? 0) > 0 &&
    !endByEdge
  const lastIndex = names.length - 1
  if (fellOff && lastIndex >= 0) flowCounts[lastIndex] = 1

  return {
    steps,
    arcCounts,
    flowCounts,
    endReached: endByEdge || fellOff,
    unknownSteps: [...unknown],
    caughtBy,
  }
}

// One visit of a run to a step.
export interface Visit {
  n: number
  step: string
  // Null while the visit is going on.
  outcome: string | null
  next: string | null
  // The last child run a pipeline step started in this visit; null when it started none.
  child: string | null
  // How the visit failed and the handler step that caught it; null when no handler caught one.
  failure: { kind: string; message: string; handler: string } | null
}

// The steps the run has been in, in order, with how each ended: an outcome, or a failure a
// handler caught. A visit the run was continued in is one visit.
export function visitsOf(events: readonly RunEvent[]): Visit[] {
  const visits: Visit[] = []
  for (const event of withoutContinuedStarts(events)) {
    if (event.step === null) continue
    if (event.kind === 'step.started') {
      visits.push({
        n: visits.length + 1,
        step: event.step,
        outcome: null,
        next: null,
        child: null,
        failure: null,
      })
    } else if (event.kind === 'child.started') {
      const started = childStartedSchema.safeParse(event.detail)
      // A child event names the visit by the run's count of steps, as `n` counts them.
      if (!started.success) continue
      const visit = visits.find((v) => v.n === started.data.visit && v.step === event.step)
      if (visit !== undefined) visit.child = started.data.child
    } else if (event.kind === 'failure.caught') {
      const caught = caughtSchema.safeParse(event.detail)
      const open = visits.findLast(
        (v) => v.step === event.step && v.outcome === null && v.failure === null,
      )
      if (caught.success && open !== undefined) open.failure = caught.data
    } else if (event.kind === 'step.finished') {
      const finished = finishedSchema.safeParse(event.detail)
      const open = visits.findLast(
        (v) => v.step === event.step && v.outcome === null && v.failure === null,
      )
      if (finished.success && open !== undefined) {
        open.outcome = finished.data.outcome
        open.next = finished.data.next === '' ? null : finished.data.next
      }
    }
  }
  return visits
}

const childStartedSchema = z.object({
  pipeline: z.string(),
  child: z.string(),
  visit: z.number(),
  attempt: z.number(),
  // What picked the pipeline of a step that chooses: a case's position from 1, or the else.
  case: z.union([z.number(), z.literal('else')]).optional(),
})

const childFinishedSchema = childStartedSchema.extend({
  status: z.enum(['completed', 'failed']),
  outcome: z.string().optional(),
  kind: z.string().optional(),
  step: z.string().optional(),
  message: z.string().optional(),
})

// How a child run ended: its outcome when it completed, or how and where it failed.
export interface ChildEnding {
  status: 'completed' | 'failed'
  outcome?: string
  kind?: string
  step?: string
  message?: string
}

// A child run that a pipeline step started.
export interface ChildRun {
  visit: number
  attempt: number
  child: string
  pipeline: string
  // The case that picked the pipeline, from 1, or the else; absent when the step names only one.
  pickedBy?: number | 'else'
  // Null while the child run goes on.
  ended: ChildEnding | null
}

// The child runs the pipeline steps of a run started, in order, each with how it ended.
export function childRunsOf(events: readonly RunEvent[]): ChildRun[] {
  const runs: ChildRun[] = []
  for (const event of events) {
    if (event.kind === 'child.started') {
      const started = childStartedSchema.safeParse(event.detail)
      if (!started.success) continue
      const { visit, attempt, child, pipeline, case: pickedBy } = started.data
      runs.push({
        visit,
        attempt,
        child,
        pipeline,
        ...(pickedBy === undefined ? {} : { pickedBy }),
        ended: null,
      })
    } else if (event.kind === 'child.finished') {
      const finished = childFinishedSchema.safeParse(event.detail)
      if (!finished.success) continue
      const run = runs.findLast((r) => r.child === finished.data.child && r.ended === null)
      if (run === undefined) continue
      const { status, outcome, kind, step, message } = finished.data
      run.ended = {
        status,
        ...(outcome === undefined ? {} : { outcome }),
        ...(kind === undefined ? {} : { kind }),
        ...(step === undefined ? {} : { step }),
        ...(message === undefined ? {} : { message }),
      }
    }
  }
  return runs
}
