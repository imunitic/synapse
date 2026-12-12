import { describe, expect, it } from 'vitest'
import type { Attention, ExecutionSummary } from './executions.ts'
import { newWaits, WaitWatch } from './wait-notices.ts'

function run(id: string, extra: Partial<ExecutionSummary> = {}): ExecutionSummary {
  return {
    id,
    name: null,
    pipeline: 'Ship',
    directory: null,
    status: 'running',
    started: '2026-12-12T10:00:00Z',
    ended: null,
    currentStep: 'Implement',
    stepsRun: 1,
    failure: null,
    failureStep: null,
    fired: [],
    attention: null,
    interactive: false,
    parent: null,
    ...extra,
  }
}

function waiting(since: string, reason = 'Which colour?\nBlue or red.'): Attention {
  return { state: 'waiting', reason, since, kind: 'question' }
}

describe('newWaits', () => {
  it('gives one notice for a waiting run, titled with the pipeline and the reason first line', () => {
    const notices = newWaits(new Set(), [run('e1', { attention: waiting('t1') })])
    expect(notices).toEqual([
      { key: 'e1 t1', id: 'e1', title: 'Ship waits for you', body: 'Which colour?' },
    ])
  })

  it('names the run in the title when it has a name', () => {
    const [notice] = newWaits(new Set(), [run('e1', { name: 'Login', attention: waiting('t1') })])
    expect(notice?.title).toBe('Ship · Login waits for you')
  })

  it('gives none for the same wait again', () => {
    const runs = [run('e1', { attention: waiting('t1') })]
    const seen = new Set(newWaits(new Set(), runs).map((notice) => notice.key))
    expect(newWaits(seen, runs)).toEqual([])
  })

  it('gives one when the same run waits again from a new time', () => {
    const seen = new Set(['e1 t1'])
    const notices = newWaits(seen, [run('e1', { attention: waiting('t2') })])
    expect(notices.map((notice) => notice.key)).toEqual(['e1 t2'])
  })

  it('gives one for an interactive run that waits too', () => {
    const attention: Attention = { state: 'waiting', reason: 'Proceed?', since: 't1', kind: null }
    const notices = newWaits(new Set(), [run('e1', { interactive: true, attention })])
    expect(notices.map((notice) => notice.body)).toEqual(['Proceed?'])
  })

  it('gives none for a run that is not waiting', () => {
    const working: Attention = { state: 'running', reason: null, since: 't1', kind: null }
    const runs = [
      run('e1', { attention: working }),
      run('e2'),
      run('e3', { status: 'completed', attention: waiting('t1') }),
    ]
    expect(newWaits(new Set(), runs)).toEqual([])
  })
})

describe('WaitWatch', () => {
  it('notifies of nothing on its first read, only of waits that start after it', () => {
    const watch = new WaitWatch()
    expect(watch.read([run('e1', { attention: waiting('t1') })])).toEqual([])
    const later = watch.read([
      run('e1', { attention: waiting('t1') }),
      run('e2', { attention: waiting('t2') }),
    ])
    expect(later.map((notice) => notice.key)).toEqual(['e2 t2'])
    expect(watch.read([run('e2', { attention: waiting('t2') })])).toEqual([])
  })

  it('after a pause, learns again and notifies of nothing that started meanwhile', () => {
    const watch = new WaitWatch()
    watch.read([])
    watch.pause()
    expect(watch.read([run('e3', { attention: waiting('t3') })])).toEqual([])
    expect(watch.read([run('e4', { attention: waiting('t4') })]).map((n) => n.key)).toEqual([
      'e4 t4',
    ])
  })
})
