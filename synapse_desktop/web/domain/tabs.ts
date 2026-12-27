// Moving tabs and closing them: where a tab dragged over another one lands, and what a close
// has to ask about first. Pure, so that the tab bar only has to show it.

import type { ExecutionSummary } from './executions.ts'
import type { Page, TerminalSession } from '../state/state.ts'

// The place between tabs a drop is at, counted from the left: before the tab hovered over when
// the pointer is in its left half, after it when it is in the right half.
export function insertionPoint(hovered: number, pointerFraction: number): number {
  return pointerFraction < 0.5 ? hovered : hovered + 1
}

// Where a tab ends up in the list when it is taken out of `from` and put at an insertion point
// of the list as it was.
export function indexAfterMove(from: number, insertion: number): number {
  return insertion > from ? insertion - 1 : insertion
}

// The first index a tab may be moved to: the Home tab is pinned first, so nothing goes before it.
export function firstMovableIndex(tabIds: readonly string[]): number {
  return tabIds[0] === 'home' ? 1 : 0
}

// The place between tabs a pointer at `x` is over, given where each tab is on the screen, left
// to right: before or after the tab it is over, as `insertionPoint` says, and after the last tab
// when it is past them all. Never before the first tab that may move.
export function insertionAt(
  spans: readonly { left: number; width: number }[],
  x: number,
  firstMovable: number,
): number {
  const hovered = spans.findIndex((span) => x < span.left + span.width)
  const span = spans[hovered]
  const point =
    span === undefined ? spans.length : insertionPoint(hovered, (x - span.left) / span.width)
  return Math.max(point, firstMovable)
}

// The nearest index a tab can be moved to.
export function clampIndex(index: number, tabIds: readonly string[]): number {
  return Math.min(Math.max(index, firstMovableIndex(tabIds)), tabIds.length - 1)
}

// What closing a tab would cut short, in a sentence, or null when it would cut nothing short: the
// page of the terminals ends the sessions whose program is still running, but not an interactive
// run that is going on, the page of a run that is going on is shown without the run being
// stopped, and the page of a run that is starting ends it. The page of a view or a report whose id
// (as `pageId` gives it) is in `unsaved` has edits that closing it drops.
export function closeWarning(
  page: Page,
  terminals: readonly TerminalSession[],
  runs: readonly ExecutionSummary[],
  unsaved: ReadonlySet<string> = new Set(),
): string | null {
  if (page.kind === 'terminals') {
    const running = terminals.filter((t) => t.ended !== true && t.kind !== 'Pipeline').length
    const runs = terminals.filter((t) => t.ended !== true && t.kind === 'Pipeline').length
    const sessions =
      running === 0
        ? null
        : running === 1
          ? 'One session is still running, and closing the tab ends it.'
          : `${running} sessions are still running, and closing the tab ends them.`
    const interactive =
      runs === 0
        ? null
        : runs === 1
          ? 'An interactive run is going on, and closing the tab does not stop it.'
          : `${runs} interactive runs are going on, and closing the tab does not stop them.`
    const said = [sessions, interactive].filter((s) => s !== null)
    return said.length === 0 ? null : said.join(' ')
  }
  // Closing the page of a run that is starting lets go of its session, which ends the run.
  if (page.kind === 'run-starting') {
    return terminals.some((t) => t.id === page.session && t.ended !== true)
      ? 'This run is starting. Closing the tab stops it.'
      : null
  }
  if (page.kind === 'execution') {
    const run = runs.find((r) => r.id === page.id)
    return run?.status === 'running'
      ? 'This run is still going. Closing the tab does not stop it.'
      : null
  }
  if (page.kind === 'view' || page.kind === 'report') {
    return unsaved.has(`${page.kind}:${page.id}`)
      ? `This ${page.kind} has edits that are not saved. Closing the tab drops them.`
      : null
  }
  if (page.kind === 'new-view') {
    return unsaved.has(`new-view:${page.view}`)
      ? `This new ${page.view} is not saved. Closing the tab drops it.`
      : null
  }
  return null
}
