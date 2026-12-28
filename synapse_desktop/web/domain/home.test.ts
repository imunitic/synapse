import { describe, expect, it } from 'vitest'
import type { ExecutionSummary } from './executions.ts'
import { sessionRows } from './home.ts'
import type { TerminalSession } from '../state/state.ts'

function run(
  id: string,
  status: ExecutionSummary['status'],
  started: string | null,
): ExecutionSummary {
  return {
    id,
    pipeline: 'P',
    directory: null,
    status,
    started,
    ended: null,
    currentStep: null,
    stepsRun: null,
    failure: null,
    failureStep: null,
    fired: [],
    attention: null,
    interactive: null,
    parent: null,
    name: null,
  }
}

describe('the sessions of the running card', () => {
  function session(id: string, kind: TerminalSession['kind'], more: Partial<TerminalSession> = {}) {
    return { id, kind, title: `T ${id}`, cwd: '', ...more } as TerminalSession
  }

  it('lists a shell as a terminal to select', () => {
    expect(sessionRows([session('a', 'Shell')], [])).toEqual([
      { kind: 'terminal', id: 'a', label: 'T a' },
    ])
  })

  it('opens the page of the run for a pipeline session with a run, not the terminals page', () => {
    expect(sessionRows([session('p', 'Pipeline', { executionId: 'exec-1' })], [])).toEqual([
      { kind: 'run', id: 'p', label: 'T p', page: { kind: 'execution', id: 'exec-1' } },
    ])
  })

  it('opens the starting page for a pipeline session whose run has no id yet', () => {
    expect(sessionRows([session('p', 'Pipeline')], [])).toEqual([
      { kind: 'run', id: 'p', label: 'T p', page: { kind: 'run-starting', session: 'p' } },
    ])
  })

  it('leaves out a session whose program has ended', () => {
    const sessions = [
      session('a', 'Shell', { ended: true }),
      session('p', 'Pipeline', { executionId: 'exec-1', ended: true }),
      session('b', 'Shell'),
    ]
    expect(sessionRows(sessions, []).map((row) => row.id)).toEqual(['b'])
  })

  it('does not list a run twice when the card already lists it as running', () => {
    const listed = run('exec-1', 'running', '2026-11-08T11:00:00Z')
    expect(sessionRows([session('p', 'Pipeline', { executionId: 'exec-1' })], [listed])).toEqual([])
  })
})
