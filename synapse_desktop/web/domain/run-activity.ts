// A run's visits to its steps, each with the sessions that ran in it, for the Activity tab.

import type { ExecutionSummary, RunEvent } from './executions.ts'
import { visitsOf, withoutContinuedStarts, type Visit } from './progress.ts'

// A step visit with its sessions, as the run's activity shows it.
export interface RunVisit {
  n: number
  step: string
  // Whether the step ran more than once in the run.
  repeated: boolean
  // Which visit to its own step this is, from 1: the run-wide n counts the other steps too.
  pass: number
  outcome: string
  running: boolean
  sessions: {
    attempt: number
    // Null while the session runs.
    succeeded: boolean | null
    transcript: string | null
  }[]
}

type Status = ExecutionSummary['status']

// How a step visit ended, in words. A visit a handler caught failed whatever the run did after;
// any other visit with no outcome is going on only while the run is; a run that failed or died
// ended it.
export function visitText(visit: Visit, status: Status): string {
  if (visit.outcome !== null) return `${visit.outcome} → ${visit.next ?? 'the run completes'}`
  if (visit.failure !== null) return `failed, caught by ${visit.failure.handler}`
  if (status === 'failed') return 'failed'
  if (status === 'interrupted') return 'interrupted'
  return 'going on'
}

function field(detail: unknown, key: string): unknown {
  return typeof detail === 'object' && detail !== null && !Array.isArray(detail)
    ? (detail as Record<string, unknown>)[key]
    : undefined
}

function text(value: unknown): string | null {
  return typeof value === 'string' && value !== '' ? value : null
}

// The sessions of each visit, in the order of the visits. A session that started is listed with
// no result until its end is recorded; the end then gives its result and its transcript. A continued
// run leaves a session without an end: it goes on when the same try is started again, to wait for
// its answer, and was cut off when another try is.
function sessionsOf(events: readonly RunEvent[]): RunVisit['sessions'][] {
  const visits: RunVisit['sessions'][] = []
  for (const event of withoutContinuedStarts(events)) {
    if (event.kind === 'step.started') {
      visits.push([])
      continue
    }
    const current = visits.at(-1)
    if (current === undefined) continue
    if (event.kind !== 'session.started' && event.kind !== 'session.finished') continue
    const given = field(event.detail, 'attempt')
    const attempt = typeof given === 'number' && Number.isFinite(given) ? given : current.length + 1
    const transcript = text(field(event.detail, 'transcript'))
    const open = current.findIndex((s) => s.attempt === attempt && s.succeeded === null)
    if (event.kind === 'session.started') {
      const began = { attempt, succeeded: null, transcript }
      if (open >= 0) current[open] = began
      else {
        for (const session of current) session.succeeded ??= false
        current.push(began)
      }
    } else {
      const done = { attempt, succeeded: field(event.detail, 'succeeded') === true, transcript }
      if (open >= 0) current[open] = done
      else current.push(done)
    }
  }
  return visits
}

// The run's visits in order. Only a run that is going on has a running visit: the one with no
// outcome yet.
export function runVisits(
  events: readonly RunEvent[],
  summary: Pick<ExecutionSummary, 'status'>,
): RunVisit[] {
  const visits = visitsOf(events)
  const sessions = sessionsOf(events)
  const counts = new Map<string, number>()
  for (const visit of visits) counts.set(visit.step, (counts.get(visit.step) ?? 0) + 1)
  const passes = new Map<string, number>()
  return visits.map((visit, i) => {
    const pass = (passes.get(visit.step) ?? 0) + 1
    passes.set(visit.step, pass)
    return {
      n: visit.n,
      step: visit.step,
      repeated: (counts.get(visit.step) ?? 0) > 1,
      pass,
      outcome: visitText(visit, summary.status),
      running: visit.outcome === null && visit.failure === null && summary.status === 'running',
      sessions: sessions[i] ?? [],
    }
  })
}
