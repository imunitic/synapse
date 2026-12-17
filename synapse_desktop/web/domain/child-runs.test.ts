import { describe, expect, it } from 'vitest'
import {
  childLine,
  childOutcomeLine,
  childSubtitle,
  lastChildByStep,
  partOfLine,
  readAgain,
  terminalFor,
} from './child-runs.ts'
import { parseEvents } from './executions.ts'
import { childRunsOf, visitsOf, type ChildRun } from './progress.ts'

const running: ChildRun = {
  visit: 3,
  attempt: 1,
  child: 'exec-child',
  pipeline: 'Build_Task',
  ended: null,
}

const summary = {
  status: 'running' as const,
  currentStep: 'Review',
  stepsRun: 1,
  failureStep: null,
}

describe('childLine', () => {
  it('says where a running child is: its step and its step number', () => {
    expect(childLine(running, summary)).toBe('on Review · step 2')
  })

  it('says a child is starting before its summary names a step', () => {
    expect(childLine(running, null)).toBe('starting')
    expect(childLine(running, { ...summary, currentStep: null })).toBe('starting')
  })

  it('gives the outcome of a child that completed', () => {
    const ended = {
      ...running,
      ended: { status: 'completed' as const, outcome: 'All_Implemented' },
    }
    expect(childLine(ended, summary)).toBe('Completed: All_Implemented')
  })

  it('gives the step a child failed at', () => {
    const ended = {
      ...running,
      ended: { status: 'failed' as const, kind: 'execution_error', step: 'Review', message: 'x' },
    }
    expect(childLine(ended, null)).toBe('Failed at Review')
  })

  it('says a child failed before its first step when the failure names none', () => {
    const ended = { ...running, ended: { status: 'failed' as const, step: '' } }
    expect(childLine(ended, null)).toBe('Failed before its first step')
  })

  it('takes a failure from the summary before the parent has recorded it', () => {
    expect(childLine(running, { ...summary, status: 'failed', failureStep: 'Test' })).toBe(
      'Failed at Test',
    )
  })
})

describe('childSubtitle', () => {
  const ended = { status: 'completed' as const, outcome: 'Approved' }

  it('names the pipeline a choice picked, while it runs and once it ended', () => {
    const picked: ChildRun = { ...running, pipeline: 'Small_Fix', pickedBy: 2 }
    expect(childSubtitle(picked, summary)).toBe('Small_Fix · on Review · step 2')
    expect(childSubtitle({ ...picked, pickedBy: 'else', ended }, summary)).toBe(
      'Small_Fix · Completed: Approved',
    )
  })

  it('is the line alone for a step that names one pipeline', () => {
    expect(childSubtitle(running, summary)).toBe('on Review · step 2')
    expect(childSubtitle({ ...running, ended }, summary)).toBe('Completed: Approved')
  })
})

describe('childOutcomeLine', () => {
  it('names the child run and how it ended', () => {
    const ended = {
      ...running,
      ended: { status: 'completed' as const, outcome: 'All_Implemented' },
    }
    expect(childOutcomeLine(ended, 'Nightly build')).toBe(
      'Child run Nightly build · Completed: All_Implemented',
    )
    expect(childOutcomeLine(running, 'exec-child')).toBe('Child run exec-child · running')
  })
})

describe('partOfLine', () => {
  it('names the parent run, the step and the visit', () => {
    expect(partOfLine({ execution: 'exec-a', step: 'Build', visit: 2 }, 'Release')).toBe(
      'Part of Release · step Build · visit 2',
    )
  })
})

describe('lastChildByStep', () => {
  const events = parseEvents(
    [
      { sequence: 1, kind: 'step.started', step: 'Plan' },
      {
        sequence: 2,
        kind: 'step.finished',
        step: 'Plan',
        detail: { outcome: 'Done', next: 'Build' },
      },
      { sequence: 3, kind: 'step.started', step: 'Build' },
      {
        sequence: 4,
        kind: 'child.started',
        step: 'Build',
        detail: { pipeline: 'Build_Task', child: 'exec-1', visit: 2, attempt: 1 },
      },
      {
        sequence: 5,
        kind: 'child.finished',
        step: 'Build',
        detail: {
          pipeline: 'Build_Task',
          child: 'exec-1',
          visit: 2,
          attempt: 1,
          status: 'failed',
          kind: 'execution_error',
          step: 'Review',
          message: 'no',
        },
      },
      {
        sequence: 6,
        kind: 'child.started',
        step: 'Build',
        detail: { pipeline: 'Build_Task', child: 'exec-2', visit: 2, attempt: 2 },
      },
    ]
      .map((e) => `${JSON.stringify({ detail: null, ...e })}\n`)
      .join(''),
  )

  it('gives each pipeline step the last child run it started, and nothing to other steps', () => {
    const byStep = lastChildByStep(visitsOf(events), childRunsOf(events))
    expect(Object.keys(byStep)).toEqual(['Build'])
    expect(byStep['Build']).toMatchObject({ child: 'exec-2', attempt: 2, ended: null })
  })
})

describe('terminalFor', () => {
  const terminals = [
    { id: 'shell', kind: 'Shell' },
    { id: 'term', kind: 'Pipeline', executionId: 'exec-parent' },
  ]
  type Up = { parent: { execution: string; step: string; visit: number } | null }
  const link = (execution: string): Up => ({ parent: { execution, step: 'Build', visit: 1 } })
  const summaries = new Map<string, Up>([
    ['exec-parent', { parent: null }],
    ['exec-child', link('exec-parent')],
    ['exec-grandchild', link('exec-child')],
    ['exec-other', { parent: null }],
  ])

  it('gives a run its own session', () => {
    expect(terminalFor(terminals, 'exec-parent', summaries)?.id).toBe('term')
  })

  it("gives a child and a grandchild the parent's session", () => {
    expect(terminalFor(terminals, 'exec-child', summaries)?.id).toBe('term')
    expect(terminalFor(terminals, 'exec-grandchild', summaries)?.id).toBe('term')
  })

  it('gives an unrelated run none, and a run whose parent is not read yet none', () => {
    expect(terminalFor(terminals, 'exec-other', summaries)).toBeUndefined()
    expect(terminalFor(terminals, 'exec-child', new Map())).toBeUndefined()
  })

  it('stops at a loop of parents', () => {
    const loop = new Map([
      ['a', link('b')],
      ['b', link('a')],
    ])
    expect(terminalFor(terminals, 'a', loop)).toBeUndefined()
  })
})

describe('readAgain', () => {
  const found = (status: 'running' | 'completed' | 'failed' | 'interrupted') =>
    new Map([['exec-a', { status }]])

  it('reads again while a run still runs', () => {
    expect(readAgain(['exec-a'], found('running'), new Set())).toBe(true)
  })

  it('stops once every run that was read has ended', () => {
    expect(readAgain(['exec-a'], found('completed'), new Set(['exec-a']))).toBe(false)
    expect(readAgain(['exec-a'], found('interrupted'), new Set())).toBe(false)
  })

  it('waits for a run without a record while its parent has not recorded it as ended', () => {
    expect(readAgain(['exec-a', 'exec-b'], found('completed'), new Set(['exec-b']))).toBe(true)
  })

  it('gives up on a run without a record once its parent has recorded it as ended', () => {
    expect(readAgain(['exec-a', 'exec-b'], found('completed'), new Set())).toBe(false)
    expect(readAgain(['exec-b'], new Map(), new Set())).toBe(false)
  })
})
