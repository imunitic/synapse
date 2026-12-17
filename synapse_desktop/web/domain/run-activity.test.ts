import { describe, expect, it } from 'vitest'
import type { RunEvent } from './executions.ts'
import { runVisits } from './run-activity.ts'

function event(sequence: number, kind: string, step: string | null, detail: unknown): RunEvent {
  return { sequence, kind, step, detail }
}

const begin = (n: number, step: string): RunEvent => event(n, 'step.started', step, null)
const end = (n: number, step: string, outcome: string, next: string): RunEvent =>
  event(n, 'step.finished', step, { outcome, next })
const open = (n: number, step: string, attempt: number, transcript: string | null): RunEvent =>
  event(n, 'session.started', step, { attempt, visit: 1, transcript, before: 'abc' })
const close = (
  n: number,
  step: string,
  attempt: number,
  succeeded: boolean,
  transcript: string | null,
): RunEvent => event(n, 'session.finished', step, { attempt, succeeded, transcript })

const running = { status: 'running' } as const

describe('runVisits', () => {
  it('has no visits for a run with no steps', () => {
    expect(runVisits([], running)).toEqual([])
  })

  it('lists a running headless visit with its session from session.started', () => {
    expect(runVisits([begin(1, 'Develop'), open(2, 'Develop', 1, '/w/1.jsonl')], running)).toEqual([
      {
        n: 1,
        step: 'Develop',
        repeated: false,
        pass: 1,
        outcome: 'going on',
        running: true,
        sessions: [{ attempt: 1, succeeded: null, transcript: '/w/1.jsonl' }],
      },
    ])
  })

  it('lists a running interactive visit the same way', () => {
    const visits = runVisits([begin(1, 'Plan'), open(2, 'Plan', 1, '/w/session.jsonl')], {
      status: 'running',
    })
    expect(visits[0]?.running).toBe(true)
    expect(visits[0]?.sessions).toEqual([
      { attempt: 1, succeeded: null, transcript: '/w/session.jsonl' },
    ])
  })

  it('takes an ended session from session.finished', () => {
    const visits = runVisits(
      [
        begin(1, 'Develop'),
        open(2, 'Develop', 1, '/w/started.jsonl'),
        close(3, 'Develop', 1, true, '/w/finished.jsonl'),
        end(4, 'Develop', 'Done', 'Test'),
      ],
      { status: 'completed' },
    )
    expect(visits[0]).toEqual({
      n: 1,
      step: 'Develop',
      repeated: false,
      pass: 1,
      outcome: 'Done → Test',
      running: false,
      sessions: [{ attempt: 1, succeeded: true, transcript: '/w/finished.jsonl' }],
    })
  })

  it('marks a step that ran twice as repeated, counting its passes apart from the run-wide visits', () => {
    const visits = runVisits(
      [
        begin(1, 'Develop'),
        close(2, 'Develop', 1, true, '/w/a.jsonl'),
        end(3, 'Develop', 'Done', 'Review'),
        begin(4, 'Review'),
        close(5, 'Review', 1, true, '/w/b.jsonl'),
        end(6, 'Review', 'Changes_Requested', 'Develop'),
        begin(7, 'Develop'),
        close(8, 'Develop', 1, true, '/w/c.jsonl'),
        end(9, 'Develop', 'Done', 'Review'),
      ],
      running,
    )
    expect(visits.map((v) => [v.n, v.step, v.repeated, v.pass])).toEqual([
      [1, 'Develop', true, 1],
      [2, 'Review', false, 1],
      [3, 'Develop', true, 2],
    ])
    expect(visits.map((v) => v.sessions[0]?.transcript)).toEqual([
      '/w/a.jsonl',
      '/w/b.jsonl',
      '/w/c.jsonl',
    ])
    expect(visits.some((v) => v.running)).toBe(false)
  })

  it('lists the tries of one visit in order', () => {
    const visits = runVisits(
      [
        begin(1, 'Develop'),
        close(2, 'Develop', 1, false, '/w/1.jsonl'),
        close(3, 'Develop', 2, true, '/w/2.jsonl'),
        end(4, 'Develop', 'Done', ''),
      ],
      { status: 'completed' },
    )
    expect(visits[0]?.outcome).toBe('Done → the run completes')
    expect(visits[0]?.sessions).toEqual([
      { attempt: 1, succeeded: false, transcript: '/w/1.jsonl' },
      { attempt: 2, succeeded: true, transcript: '/w/2.jsonl' },
    ])
  })

  it('gives a second try its own entry while the first has ended', () => {
    const visits = runVisits(
      [
        begin(1, 'Develop'),
        open(2, 'Develop', 1, '/w/1.jsonl'),
        close(3, 'Develop', 1, false, '/w/1.jsonl'),
        open(4, 'Develop', 2, '/w/2.jsonl'),
      ],
      running,
    )
    expect(visits[0]?.sessions).toEqual([
      { attempt: 1, succeeded: false, transcript: '/w/1.jsonl' },
      { attempt: 2, succeeded: null, transcript: '/w/2.jsonl' },
    ])
  })

  it('keeps a visit with no transcript', () => {
    const visits = runVisits(
      [begin(1, 'Test'), close(2, 'Test', 1, true, null), end(3, 'Test', 'Done', '')],
      { status: 'completed' },
    )
    expect(visits[0]?.sessions).toEqual([{ attempt: 1, succeeded: true, transcript: null }])
  })

  it('has no running visit in a failed run', () => {
    const visits = runVisits([begin(1, 'Test'), close(2, 'Test', 1, false, '/w/t.jsonl')], {
      status: 'failed',
    })
    expect(visits[0]).toMatchObject({ outcome: 'failed', running: false })
  })

  it('has no running visit in an interrupted run', () => {
    const visits = runVisits([begin(1, 'Test'), open(2, 'Test', 1, '/w/t.jsonl')], {
      status: 'interrupted',
    })
    expect(visits[0]).toMatchObject({ outcome: 'interrupted', running: false })
  })

  it('says a visit a handler caught failed and names the handler, in a run that goes on', () => {
    const caught = event(2, 'failure.caught', 'Build', {
      kind: 'execution_error',
      message: 'm',
      handler: 'Diagnose',
      visit: 1,
      child: null,
    })
    const visits = runVisits([begin(1, 'Build'), caught, begin(3, 'Diagnose')], running)
    expect(visits[0]).toMatchObject({ outcome: 'failed, caught by Diagnose', running: false })
    expect(visits[1]).toMatchObject({ step: 'Diagnose', outcome: 'going on', running: true })
  })

  describe('of a run that was continued', () => {
    const goOn = (n: number, step: string): RunEvent =>
      event(n, 'run.continued', step, { after: 'interrupted', failure: null })

    it('shows the try that was cut off and the next one in one visit', () => {
      const visits = runVisits(
        [
          begin(1, 'Develop'),
          open(2, 'Develop', 1, '/w/1.jsonl'),
          goOn(3, 'Develop'),
          begin(4, 'Develop'),
          open(5, 'Develop', 2, '/w/2.jsonl'),
        ],
        running,
      )
      expect(visits).toHaveLength(1)
      expect(visits[0]).toMatchObject({ n: 1, repeated: false, pass: 1, running: true })
      expect(visits[0]?.sessions).toEqual([
        { attempt: 1, succeeded: false, transcript: '/w/1.jsonl' },
        { attempt: 2, succeeded: null, transcript: '/w/2.jsonl' },
      ])
    })

    it('keeps one try for a session that waits for its answer again', () => {
      const visits = runVisits(
        [
          begin(1, 'Develop'),
          open(2, 'Develop', 1, '/w/1.jsonl'),
          goOn(3, 'Develop'),
          begin(4, 'Develop'),
          open(5, 'Develop', 1, '/w/1.jsonl'),
        ],
        running,
      )
      expect(visits.map((v) => v.sessions)).toEqual([
        [{ attempt: 1, succeeded: null, transcript: '/w/1.jsonl' }],
      ])
    })

    it('gives the steps after it their own sessions', () => {
      const visits = runVisits(
        [
          begin(1, 'Develop'),
          close(2, 'Develop', 1, false, '/w/1.jsonl'),
          goOn(3, 'Develop'),
          begin(4, 'Develop'),
          close(5, 'Develop', 2, true, '/w/2.jsonl'),
          end(6, 'Develop', 'Done', 'Test'),
          begin(7, 'Test'),
          open(8, 'Test', 1, '/w/3.jsonl'),
        ],
        running,
      )
      expect(visits.map((v) => [v.step, v.sessions.map((s) => s.transcript)])).toEqual([
        ['Develop', ['/w/1.jsonl', '/w/2.jsonl']],
        ['Test', ['/w/3.jsonl']],
      ])
    })
  })
})
