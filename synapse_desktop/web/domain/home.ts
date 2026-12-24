// What the home page's cards say, worked out from what the pages already know.

import type { ExecutionSummary } from './executions.ts'
import { terminalName, type Page, type TerminalSession } from '../state/state.ts'

// A line of the "Running now" card for a session whose program is running.
export type SessionRow =
  // A shell or harness terminal, which is selected on the terminals page.
  | { kind: 'terminal'; id: string; label: string }
  // A pipeline's session, which is shown on the page of its run.
  | { kind: 'run'; id: string; label: string; page: Page }

// The running sessions as lines of the card. One whose program has ended is kept only for its output
// to be read, so it is left out. A pipeline's session is not on the terminals page: it
// is on the page of its run, or on the starting page until the run has an id. A run that the card
// already lists as running is not listed a second time.
export function sessionRows(
  sessions: readonly TerminalSession[],
  running: readonly ExecutionSummary[],
): SessionRow[] {
  return sessions.flatMap((session): SessionRow[] => {
    if (session.ended === true) return []
    const label = terminalName(session)
    if (session.kind !== 'Pipeline') return [{ kind: 'terminal', id: session.id, label }]
    const id = session.executionId
    if (id === undefined) {
      return [
        { kind: 'run', id: session.id, label, page: { kind: 'run-starting', session: session.id } },
      ]
    }
    if (running.some((run) => run.id === id)) return []
    return [{ kind: 'run', id: session.id, label, page: { kind: 'execution', id } }]
  })
}
