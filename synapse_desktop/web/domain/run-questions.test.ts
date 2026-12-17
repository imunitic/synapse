import { describe, expect, it } from 'vitest'
import type { RunEvent } from './executions.ts'
import { questionsOf } from './run-questions.ts'

// Events of a step named Work, numbered from 1.
function events(...given: [kind: string, detail?: unknown][]): RunEvent[] {
  return given.map(([kind, detail], i) => ({
    sequence: i + 1,
    kind,
    step: 'Work',
    detail: detail ?? null,
  }))
}

const question = { reason: 'Which file should I change?', kind: 'question' }
const edge = { edge: 0, from: 'Work', to: 'End', ask: true }
const result = { reason: 'Work ended.\noutcome: Blocked', kind: 'edge' }

describe('questionsOf', () => {
  it('gives a question with the answer of the person', () => {
    const asked = events(
      ['step.started'],
      ['session.waiting', question],
      ['session.answered', { answer: 'a.txt' }],
      ['session.finished', { attempt: 1, succeeded: true }],
    )
    expect(questionsOf(asked, false)).toEqual([
      {
        sequence: 2,
        step: 'Work',
        text: 'Which file should I change?',
        answer: { kind: 'text', text: 'a.txt' },
        by: null,
      },
    ])
  })

  it('says who answered for the person', () => {
    const asked = events(
      ['session.waiting', question],
      ['session.answered', { answer: 'a.txt', by: 'claude' }],
      ['session.waiting', { ...question, reason: 'And which line?' }],
      ['session.answered', { answer: 'the first' }],
    )
    expect(questionsOf(asked, false).map((q) => [q.text, q.by])).toEqual([
      ['Which file should I change?', 'claude'],
      ['And which line?', null],
    ])
  })

  it('gives an edge with Ask once, with instructions and then taken', () => {
    const asked = events(
      ['edge.asked', edge],
      ['session.waiting', result],
      ['session.answered', { answer: 'try again', by: 'claude' }],
      [
        'edge.answered',
        { ...edge, answer: 'instructions', instructions: 'try again', by: 'claude' },
      ],
      ['session.started', { attempt: 1, continued: true }],
      ['session.finished', { attempt: 1, succeeded: true }],
      ['edge.asked', edge],
      ['session.waiting', result],
      ['session.answered', { take: true }],
      ['edge.answered', { ...edge, answer: 'take' }],
      ['step.finished', { outcome: 'Blocked', next: '' }],
    )
    expect(questionsOf(asked, false).map((q) => [q.text, q.answer, q.by])).toEqual([
      [result.reason, { kind: 'text', text: 'try again' }, 'claude'],
      [result.reason, { kind: 'take' }, null],
    ])
  })

  it('gives the edges an interactive run asks about, which it records with no wait', () => {
    const extension = { edge: 1, from: 'Review', to: 'Work', extension: 1, max_extensions: 3 }
    const asked = events(
      ['edge.asked', edge],
      ['edge.answered', { ...edge, answer: 'take' }],
      ['edge.asked', extension],
      ['edge.answered', { ...extension, answer: 'yes' }],
    )
    expect(questionsOf(asked, true).map((q) => [q.text, q.answer])).toEqual([
      ['Take the edge Work → End?', { kind: 'take' }],
      ['Take the edge Review → Work once more? Extension 1 of 3.', { kind: 'yes' }],
    ])
    // Without a terminal the run answers an extension itself.
    expect(questionsOf(asked.slice(2), false)).toEqual([])
  })

  it('says a question was answered in a terminal, which leaves no text', () => {
    const resumed = events(['session.waiting', { reason: 'Which?' }], ['session.resumed'])
    expect(questionsOf(resumed, true)[0]?.answer).toEqual({ kind: 'terminal' })
    const attached = events(
      ['session.waiting', question],
      ['session.attached', { pid: 1 }],
      ['session.waiting', { ...question, reason: 'the answer is not a result' }],
      ['session.finished', { attempt: 1, succeeded: true }],
    )
    expect(questionsOf(attached, false).map((q) => [q.text, q.answer])).toEqual([
      [question.reason, { kind: 'terminal' }],
    ])
    const atEdge = events(
      ['edge.asked', edge],
      ['session.waiting', result],
      ['session.attached', { pid: 1 }],
      ['edge.answered', { ...edge, answer: 'attached' }],
    )
    expect(questionsOf(atEdge, false)[0]?.answer).toEqual({ kind: 'terminal' })
  })

  it('leaves a question with no answer while it waits, after a terminal let go, and when the step failed', () => {
    expect(questionsOf(events(['session.waiting', question]), false)[0]?.answer).toBeNull()
    const detached = events(
      ['session.waiting', question],
      ['session.attached', { pid: 1 }],
      ['session.detached'],
      ['failure.caught', { kind: 'unanswered', message: 'nobody answered', handler: 'Work' }],
      ['session.waiting', question],
      ['session.answered', { answer: 'late' }],
    )
    expect(questionsOf(detached, false).map((q) => q.answer)).toEqual([
      null,
      { kind: 'text', text: 'late' },
    ])
  })

  it('is empty for a run that asked nothing, and passes over a detail it cannot read', () => {
    expect(questionsOf(events(['run.started'], ['step.started']), false)).toEqual([])
    expect(questionsOf(events(['session.waiting', 5], ['session.answered', {}]), false)).toEqual([])
  })
})
