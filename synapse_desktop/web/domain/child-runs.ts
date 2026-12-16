// What the pages say about child runs: the run a pipeline step started, and the run that started
// a child. Only text is made here; the pages draw it and link it.

import type { ExecutionSummary, ParentLink } from './executions.ts'
import type { ChildEnding, ChildRun, Visit } from './progress.ts'

type ChildSummary = Pick<ExecutionSummary, 'status' | 'currentStep' | 'stepsRun' | 'failureStep'>

// How a child run ended, in words: its outcome, or the step it failed at.
function endingText(ended: ChildEnding): string {
  if (ended.status === 'completed') return `Completed: ${ended.outcome ?? 'done'}`
  return ended.step === undefined || ended.step === ''
    ? 'Failed before its first step'
    : `Failed at ${ended.step}`
}

// The line under a pipeline step's name: where its child run is while it runs, read from the
// child's summary, and how it ended once the parent has recorded that. The box already names the
// step and shows the pipeline icon, and the line links to the child run, so the child pipeline's
// name is left out. The step number is the child's count of steps, as its own page numbers them.
export function childLine(child: ChildRun, summary: ChildSummary | null): string {
  if (child.ended !== null) return endingText(child.ended)
  if (summary === null || summary.currentStep === null) return 'starting'
  if (summary.status === 'failed') {
    return `Failed at ${summary.failureStep ?? summary.currentStep}`
  }
  if (summary.status === 'interrupted') return 'interrupted'
  return `on ${summary.currentStep} · step ${(summary.stepsRun ?? 0) + 1}`
}

// `childLine`, after the child's pipeline when the step chose it: the box then shows only that
// there is a choice, not what was picked.
export function childSubtitle(child: ChildRun, summary: ChildSummary | null): string {
  const line = childLine(child, summary)
  return child.pickedBy === undefined ? line : `${child.pipeline} · ${line}`
}

// Whether the summaries of the runs `wanted` are worth reading again: one of them still runs, or
// one could not be read and is `pending`, a child run its parent has not yet recorded as ended. A
// run that could not be read and is not pending (a child whose process never started, one that
// ended without a record, or one whose record was removed) is not waited for.
export function readAgain(
  wanted: readonly string[],
  found: ReadonlyMap<string, Pick<ExecutionSummary, 'status'>>,
  pending: ReadonlySet<string>,
): boolean {
  return wanted.some((id) => {
    const summary = found.get(id)
    return summary === undefined ? pending.has(id) : summary.status === 'running'
  })
}

// The line above a pipeline step visit's outcome: the child run it started and how that ended.
export function childOutcomeLine(child: ChildRun, label: string): string {
  return `Child run ${label} · ${child.ended === null ? 'running' : endingText(child.ended)}`
}

// The line at the top of a child run's page, naming the run, step and visit that started it.
export function partOfLine(parent: ParentLink, label: string): string {
  return `Part of ${label} · step ${parent.step} · visit ${parent.visit}`
}

// The child run each pipeline step started last, by the step's name: the one its box shows.
export function lastChildByStep(
  visits: readonly Visit[],
  children: readonly ChildRun[],
): Record<string, ChildRun> {
  const byStep: Record<string, ChildRun> = {}
  for (const visit of visits) {
    if (visit.child === null) continue
    const child = children.findLast((c) => c.child === visit.child)
    if (child !== undefined) byStep[visit.step] = child
  }
  return byStep
}

// The terminal session of the run `executionId`: the interactive run's own, or that of its nearest
// ancestor, found by following each run's `parent` through `summaries`. A child of an interactive
// run runs in its parent's terminal, so its page finds that one. None when no run up the line has
// a session.
export function terminalFor<T extends { kind: string; executionId?: string }>(
  terminals: readonly T[],
  executionId: string,
  summaries: ReadonlyMap<string, Pick<ExecutionSummary, 'parent'>>,
): T | undefined {
  const seen = new Set<string>()
  let run: string | undefined = executionId
  while (run !== undefined && !seen.has(run)) {
    seen.add(run)
    const at = run
    const session = terminals.find((t) => t.kind === 'Pipeline' && t.executionId === at)
    if (session !== undefined) return session
    run = summaries.get(run)?.parent?.execution
  }
  return undefined
}
