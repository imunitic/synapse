import { describe, expect, it } from 'vitest'
import { parseEvents } from './executions.ts'
import { DEVELOP_FEATURE_SHOW, FAILED_EVENTS, LOOP_EVENTS } from './fixtures.ts'
import { childRunsOf, progressOf, visitsOf } from './progress.ts'
import type { PipelineDescription } from './pipelines.ts'

const develop = JSON.parse(DEVELOP_FEATURE_SHOW) as PipelineDescription

describe('progressOf a run that looped once and completed', () => {
  const progress = progressOf(develop, parseEvents(LOOP_EVENTS), {
    status: 'completed',
    currentStep: null,
    failureStep: null,
    fired: [1],
  })

  it('counts the visits of each step', () => {
    expect(progress.steps['Develop']).toMatchObject({ visits: 2, state: 'done', outcome: 'Done' })
    expect(progress.steps['Test']).toMatchObject({ visits: 2, state: 'done' })
    expect(progress.steps['Review']).toMatchObject({
      visits: 2,
      state: 'done',
      outcome: 'Approved',
    })
  })

  it('counts the back edge as taken once', () => {
    expect(progress.arcCounts).toEqual({ 0: 1 })
  })

  it('counts the passes between neighbours that no edge made', () => {
    // Develop to Test and Test to Review happened twice each; Review is last.
    expect(progress.flowCounts).toEqual([2, 2, 1])
  })

  it('says the run reached its end by falling off the last step', () => {
    expect(progress.endReached).toBe(true)
    expect(progress.unknownSteps).toEqual([])
  })
})

describe('progressOf a run that failed', () => {
  const progress = progressOf(develop, parseEvents(FAILED_EVENTS), {
    status: 'failed',
    currentStep: null,
    failureStep: 'Test',
    fired: [0],
  })

  it('marks the step that failed and the one before it as done', () => {
    expect(progress.steps['Develop']?.state).toBe('done')
    expect(progress.steps['Test']?.state).toBe('failed')
    expect(progress.steps['Review']).toMatchObject({ state: 'idle', visits: 0 })
  })

  it('does not reach the end', () => {
    expect(progress.endReached).toBe(false)
    expect(progress.flowCounts).toEqual([1, 0, 0])
  })
})

describe('progressOf a run that is going or died', () => {
  const events = parseEvents(
    [
      '{"sequence":1,"kind":"run.started","step":"Develop","detail":{"pipeline":"P"}}',
      '{"sequence":2,"kind":"step.started","step":"Develop","detail":null}',
      '',
    ].join('\n'),
  )

  it('marks the step it is in as current', () => {
    const progress = progressOf(develop, events, {
      status: 'running',
      currentStep: 'Develop',
      failureStep: null,
      fired: [0],
    })
    expect(progress.steps['Develop']).toMatchObject({ state: 'current', visits: 1 })
  })

  it('marks it as interrupted when the run died there', () => {
    const progress = progressOf(develop, events, {
      status: 'interrupted',
      currentStep: 'Develop',
      failureStep: null,
      fired: [0],
    })
    expect(progress.steps['Develop']?.state).toBe('interrupted')
  })
})

describe('progressOf with a pipeline that has changed', () => {
  it('reports the steps of the events that the pipeline does not have', () => {
    const events = parseEvents('{"sequence":1,"kind":"step.started","step":"Gone","detail":null}\n')
    const progress = progressOf(develop, events, {
      status: 'completed',
      currentStep: null,
      failureStep: null,
      fired: [],
    })
    expect(progress.unknownSteps).toEqual(['Gone'])
  })
})

describe('visitsOf', () => {
  it('lists the visits in order, with the outcome and where control went', () => {
    const visits = visitsOf(parseEvents(LOOP_EVENTS))
    expect(visits).toHaveLength(6)
    expect(visits[2]).toEqual({
      n: 3,
      step: 'Review',
      outcome: 'Changes_Requested',
      next: 'Develop',
      child: null,
      failure: null,
    })
    expect(visits[5]).toEqual({
      n: 6,
      step: 'Review',
      outcome: 'Approved',
      next: null,
      child: null,
      failure: null,
    })
  })

  it('leaves the visit that is going on without an outcome', () => {
    const visits = visitsOf(
      parseEvents('{"sequence":1,"kind":"step.started","step":"Develop","detail":null}\n'),
    )
    expect(visits).toEqual([
      { n: 1, step: 'Develop', outcome: null, next: null, child: null, failure: null },
    ])
  })
})

describe('a session.started event', () => {
  const text = (withStarted: boolean): string =>
    [
      '{"sequence":1,"kind":"step.started","step":"Develop","detail":null}',
      withStarted
        ? '{"sequence":2,"kind":"session.started","step":"Develop","detail":{"attempt":1,"visit":1,"transcript":"/w/t.jsonl","before":null}}'
        : '',
      '{"sequence":3,"kind":"session.finished","step":"Develop","detail":{"attempt":1,"succeeded":true,"transcript":null}}',
      '',
    ]
      .filter((l) => l !== '')
      .join('\n') + '\n'
  const summary: Parameters<typeof progressOf>[2] = {
    status: 'running',
    currentStep: 'Develop',
    failureStep: null,
    fired: [0],
  }

  it('changes nothing in the progress or the visits', () => {
    expect(progressOf(develop, parseEvents(text(true)), summary)).toEqual(
      progressOf(develop, parseEvents(text(false)), summary),
    )
    expect(visitsOf(parseEvents(text(true)))).toEqual(visitsOf(parseEvents(text(false))))
  })
})

// The events of a run whose step Build ran the pipeline Compile as a child run.
function childEvents(lines: readonly object[]): string {
  return lines.map((line, i) => JSON.stringify({ sequence: i + 1, ...line })).join('\n') + '\n'
}

const started = (child: string, attempt: number) => ({
  kind: 'child.started',
  step: 'Build',
  detail: { pipeline: 'Compile', child, visit: 2, attempt },
})

const STEPS = [
  { kind: 'step.started', step: 'Plan', detail: null },
  { kind: 'step.finished', step: 'Plan', detail: { outcome: 'Done', next: 'Build' } },
  { kind: 'step.started', step: 'Build', detail: null },
]

describe('childRunsOf', () => {
  it('gives a child run that started and finished, with how it ended', () => {
    const events = parseEvents(
      childEvents([
        ...STEPS,
        started('exec-c1', 1),
        {
          kind: 'child.finished',
          step: 'Build',
          detail: { ...started('exec-c1', 1).detail, status: 'completed', outcome: 'Approved' },
        },
      ]),
    )
    expect(childRunsOf(events)).toEqual([
      {
        visit: 2,
        attempt: 1,
        child: 'exec-c1',
        pipeline: 'Compile',
        ended: { status: 'completed', outcome: 'Approved' },
      },
    ])
  })

  it('gives a child run that goes on without an ending', () => {
    const events = parseEvents(childEvents([...STEPS, started('exec-c1', 1)]))
    expect(childRunsOf(events)).toEqual([
      { visit: 2, attempt: 1, child: 'exec-c1', pipeline: 'Compile', ended: null },
    ])
  })

  it('gives each attempt its own child run, a failed one with where and why', () => {
    const failed = {
      status: 'failed',
      kind: 'execution_error',
      step: 'Link',
      message: 'the session ran past its limit',
    }
    const events = parseEvents(
      childEvents([
        ...STEPS,
        started('exec-c1', 1),
        {
          kind: 'child.finished',
          step: 'Build',
          detail: { ...started('exec-c1', 1).detail, ...failed },
        },
        started('exec-c2', 2),
      ]),
    )
    expect(childRunsOf(events)).toEqual([
      { visit: 2, attempt: 1, child: 'exec-c1', pipeline: 'Compile', ended: failed },
      { visit: 2, attempt: 2, child: 'exec-c2', pipeline: 'Compile', ended: null },
    ])
  })

  it('says which case picked the pipeline, and nothing for a step that names one', () => {
    const picked = (by?: number | 'else') => {
      const event = started('exec-c1', 1)
      const detail = by === undefined ? event.detail : { ...event.detail, case: by }
      return childRunsOf(parseEvents(childEvents([...STEPS, { ...event, detail }])))[0]
    }
    expect(picked(2)).toMatchObject({ pipeline: 'Compile', pickedBy: 2 })
    expect(picked('else')).toMatchObject({ pipeline: 'Compile', pickedBy: 'else' })
    expect(picked()).toBeDefined()
    expect(picked()).not.toHaveProperty('pickedBy')
  })

  it('gives none for a run without pipeline steps', () => {
    expect(childRunsOf(parseEvents(LOOP_EVENTS))).toEqual([])
  })
})

describe('visitsOf a run with a pipeline step', () => {
  it('gives the visit the last child run it started', () => {
    const events = parseEvents(
      childEvents([...STEPS, started('exec-c1', 1), started('exec-c2', 2)]),
    )
    expect(visitsOf(events).map((v) => v.child)).toEqual([null, 'exec-c2'])
  })
})

describe('a failure a handler caught', () => {
  // Develop fails and Review, standing in for a handler, catches it; the run is now in Review.
  const caught = { kind: 'execution_error', message: 'the session ran past its limit' }
  const events = parseEvents(
    childEvents([
      { kind: 'step.started', step: 'Develop', detail: null },
      {
        kind: 'failure.caught',
        step: 'Develop',
        detail: { ...caught, handler: 'Review', visit: 1, child: null },
      },
      { kind: 'step.started', step: 'Review', detail: null },
    ]),
  )

  it('gives the visit its failure, and the handler visit follows as the next visit', () => {
    expect(visitsOf(events)).toEqual([
      {
        n: 1,
        step: 'Develop',
        outcome: null,
        next: null,
        child: null,
        failure: { ...caught, handler: 'Review' },
      },
      { n: 2, step: 'Review', outcome: null, next: null, child: null, failure: null },
    ])
  })

  it('says which handler caught the step, marks it failed and the handler current', () => {
    const progress = progressOf(develop, events, {
      status: 'running',
      currentStep: 'Review',
      failureStep: null,
      fired: [0],
    })
    expect(progress.caughtBy).toEqual({ Develop: 'Review' })
    expect(progress.steps['Develop']).toMatchObject({ state: 'failed', visits: 1 })
    expect(progress.steps['Review']?.state).toBe('current')
  })

  it('keeps the step current when the run is back in it', () => {
    const progress = progressOf(develop, events, {
      status: 'running',
      currentStep: 'Develop',
      failureStep: null,
      fired: [0],
    })
    expect(progress.steps['Develop']?.state).toBe('current')
  })

  it('clears the mark once a later visit of the step finishes', () => {
    const recovered = parseEvents(
      childEvents([
        { kind: 'step.started', step: 'Develop', detail: null },
        {
          kind: 'failure.caught',
          step: 'Develop',
          detail: { ...caught, handler: 'Review', visit: 1, child: null },
        },
        { kind: 'step.started', step: 'Review', detail: null },
        { kind: 'step.finished', step: 'Review', detail: { outcome: 'Fixed', next: 'Develop' } },
        { kind: 'step.started', step: 'Develop', detail: null },
        { kind: 'step.finished', step: 'Develop', detail: { outcome: 'Done', next: 'End' } },
      ]),
    )
    const progress = progressOf(develop, recovered, {
      status: 'completed',
      currentStep: null,
      failureStep: null,
      fired: [],
    })
    expect(progress.caughtBy).toEqual({})
    expect(progress.steps['Develop']).toMatchObject({ state: 'done', visits: 2, outcome: 'Done' })
  })

  it('catches nothing in a run without caught failures', () => {
    const progress = progressOf(develop, parseEvents(LOOP_EVENTS), {
      status: 'completed',
      currentStep: null,
      failureStep: null,
      fired: [1],
    })
    expect(progress.caughtBy).toEqual({})
  })
})

describe('a run that was continued', () => {
  const plan = [
    { kind: 'step.started', step: 'Develop', detail: null },
    { kind: 'step.finished', step: 'Develop', detail: { outcome: 'Done', next: 'Test' } },
    { kind: 'step.started', step: 'Test', detail: null },
  ]
  const continued = {
    kind: 'run.continued',
    step: 'Test',
    detail: { after: 'interrupted', failure: null },
  }
  const again = { kind: 'step.started', step: 'Test', detail: null }
  const done = { kind: 'step.finished', step: 'Test', detail: { outcome: 'Done', next: 'Review' } }
  const read = (lines: readonly object[]) => parseEvents(childEvents(lines))
  const steps = (lines: readonly object[]) =>
    visitsOf(read(lines)).map((v) => [v.n, v.step, v.outcome])

  it('has one visit to the step it was continued in, however often it was', () => {
    const lines = [...plan, continued, again, continued, again, done]
    expect(steps(lines)).toEqual([
      [1, 'Develop', 'Done'],
      [2, 'Test', 'Done'],
    ])
    const progress = progressOf(develop, read(lines), {
      status: 'running',
      currentStep: 'Review',
      failureStep: null,
      fired: [0],
    })
    expect(progress.steps['Test']).toMatchObject({ state: 'done', visits: 1, outcome: 'Done' })
  })

  it('counts the visits after it as the run does, so a child run finds its visit', () => {
    const child = {
      kind: 'child.started',
      step: 'Review',
      detail: { pipeline: 'Compile', child: 'exec-c1', visit: 3, attempt: 1 },
    }
    const review = { kind: 'step.started', step: 'Review', detail: null }
    const visits = visitsOf(read([...plan, continued, again, done, review, child]))
    expect(visits.map((v) => [v.n, v.child])).toEqual([
      [1, null],
      [2, null],
      [3, 'exec-c1'],
    ])
  })

  it('has a visit of its own for a step that had not started yet', () => {
    expect(steps([...plan.slice(0, 2), continued, again])).toEqual([
      [1, 'Develop', 'Done'],
      [2, 'Test', null],
    ])
  })

  it('has a visit of its own for a step the run comes back to later', () => {
    const back = { ...done, detail: { outcome: 'Again', next: 'Test' } }
    expect(steps([...plan, continued, again, back, again])).toEqual([
      [1, 'Develop', 'Done'],
      [2, 'Test', 'Again'],
      [3, 'Test', null],
    ])
  })
})
