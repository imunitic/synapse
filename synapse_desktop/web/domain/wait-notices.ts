// The system notifications for runs that start waiting for a person: one per wait, so a run that
// waits again later notifies again, and the same wait never twice.

import { waitingFor, type ExecutionSummary } from './executions.ts'

// A notification that a run waits.
export interface WaitNotice {
  // What makes this wait this one: the run and when it started waiting.
  key: string
  // The run's execution id.
  id: string
  title: string
  body: string
}

// The waits among `runs` that are not in `seen`, any kind of run (with or without a terminal).
export function newWaits(
  seen: ReadonlySet<string>,
  runs: readonly ExecutionSummary[],
): WaitNotice[] {
  const notices: WaitNotice[] = []
  for (const run of runs) {
    const reason = waitingFor(run)
    if (reason === null || run.attention === null) continue
    const key = `${run.id} ${run.attention.since}`
    if (seen.has(key)) continue
    const pipeline = run.pipeline ?? 'A pipeline'
    const title =
      run.name === null ? `${pipeline} waits for you` : `${pipeline} · ${run.name} waits for you`
    const body =
      reason
        .split('\n')
        .find((line) => line.trim() !== '')
        ?.trim() ?? ''
    notices.push({ key, id: run.id, title, body })
  }
  return notices
}

// What a notifier remembers between its reads of the runs. The first read only learns the waits
// that are already there, so starting the app, or turning the setting on, notifies of nothing old.
export class WaitWatch {
  private readonly seen = new Set<string>()
  private primed = false

  // The waits among `runs` to notify of: those not seen before, and none on the first read.
  read(runs: readonly ExecutionSummary[]): WaitNotice[] {
    const notices = newWaits(this.seen, runs)
    for (const notice of notices) this.seen.add(notice.key)
    if (this.primed) return notices
    this.primed = true
    return []
  }

  // The notifier stopped reading: the next read learns again, and notifies of nothing.
  pause(): void {
    this.primed = false
  }
}
