// What a run asked a person, and what it was answered, from its events: the questions of its steps,
// the edges it waited to take, the commands that ran very long and the steps past its limit.

import { z } from 'zod'
import type { RunEvent, WaitKind } from './executions.ts'

// How a question was answered: with a text (at an edge, instructions for the step), by taking the
// edge, waiting longer for a command or allowing more steps (all three are `take`), with yes or no to
// one more extension of an edge, or in a terminal, which leaves no text. A question about a command
// is withdrawn when the command's session goes on or ends before anybody answers.
export type QuestionAnswer =
  { kind: 'text'; text: string } | { kind: 'take' | 'yes' | 'no' | 'terminal' | 'withdrawn' }

// A question a run asked, with its answer.
export interface RunQuestion {
  // The sequence number of the event that asked it.
  sequence: number
  step: string
  // What it is about; `question` in a run with a terminal, which does not say unless it is an edge.
  kind: WaitKind
  text: string
  // Null while nobody has answered, and for a question that was never answered.
  answer: QuestionAnswer | null
  // Who answered for the person, as `synapse-pipeline answer --by` named them; null when the
  // person answered, and when there is no answer.
  by: string | null
}

const waitingSchema = z.object({
  reason: z.string(),
  // Absent in a run with a terminal.
  kind: z.enum(['question', 'edge', 'command', 'steps']).optional(),
})

const answeredSchema = z.union([
  z.object({ answer: z.string(), by: z.string().optional() }),
  z.object({ take: z.literal(true), by: z.string().optional() }),
])

const edgeAskedSchema = z.object({
  from: z.string(),
  to: z.string(),
  ask: z.boolean().optional(),
  extension: z.number().optional(),
  max_extensions: z.number().optional(),
})

const edgeAnsweredSchema = z.object({
  answer: z.enum(['take', 'instructions', 'attached', 'yes', 'no']),
  instructions: z.string().optional(),
  by: z.string().optional(),
})

function edgeText(edge: z.infer<typeof edgeAskedSchema>): string {
  const name = `${edge.from} → ${edge.to}`
  return edge.ask === true
    ? `Take the edge ${name}?`
    : `Take the edge ${name} once more? Extension ${edge.extension ?? '?'} of ${edge.max_extensions ?? '?'}.`
}

function edgeAnswer(detail: z.infer<typeof edgeAnsweredSchema>): QuestionAnswer {
  switch (detail.answer) {
    case 'instructions':
      return { kind: 'text', text: detail.instructions ?? '' }
    case 'attached':
      return { kind: 'terminal' }
    default:
      return { kind: detail.answer }
  }
}

// The questions in the order they were asked. `interactive` is what the record says of the run: one
// without a terminal answers no to an extension by itself, which is no question to a person.
export function questionsOf(
  events: readonly RunEvent[],
  interactive: boolean | null,
): RunQuestion[] {
  const questions: RunQuestion[] = []
  // The question that waits for an answer, and whether a person has its session open in a terminal.
  const now = { open: null as RunQuestion | null, attached: false }

  function ask(event: RunEvent, text: string, kind: WaitKind) {
    const asked: RunQuestion = {
      sequence: event.sequence,
      step: event.step ?? '',
      kind,
      text,
      answer: null,
      by: null,
    }
    questions.push(asked)
    Object.assign(now, { open: asked, attached: false })
  }
  function answer(given: QuestionAnswer, by?: string) {
    if (now.open === null) return
    now.open.answer = given
    now.open.by = by ?? null
    now.open = null
  }

  for (const event of events) {
    switch (event.kind) {
      case 'edge.asked': {
        const asked = edgeAskedSchema.safeParse(event.detail)
        if (!asked.success || (asked.data.ask !== true && interactive === false)) break
        ask(event, edgeText(asked.data), 'edge')
        break
      }
      case 'session.waiting': {
        const waiting = waitingSchema.safeParse(event.detail)
        // What an attached session gave was not a result: the run says so and goes on waiting for
        // an answer to the same question.
        if (!waiting.success || (now.open !== null && now.attached)) break
        // The edge was asked about just before; the reason has the step's result as well.
        if (waiting.data.kind === 'edge' && now.open?.kind === 'edge') {
          now.open.text = waiting.data.reason
          break
        }
        ask(event, waiting.data.reason, waiting.data.kind ?? 'question')
        break
      }
      case 'session.answered': {
        const answered = answeredSchema.safeParse(event.detail)
        if (!answered.success) break
        answer(
          'take' in answered.data ? { kind: 'take' } : { kind: 'text', text: answered.data.answer },
          answered.data.by,
        )
        break
      }
      // An edge of a run without a terminal has its answer from `session.answered` already.
      case 'edge.answered': {
        const answered = edgeAnsweredSchema.safeParse(event.detail)
        if (answered.success && now.open?.kind === 'edge') {
          answer(edgeAnswer(answered.data), answered.data.by)
        }
        break
      }
      case 'session.withdrawn':
        answer({ kind: 'withdrawn' })
        break
      case 'session.attached':
        now.attached = true
        break
      case 'session.detached':
        now.attached = false
        break
      case 'session.resumed':
        answer({ kind: 'terminal' })
        break
      // The session is over: with a result from the terminal it was open in, or with no answer.
      case 'session.finished':
      case 'step.finished':
      case 'failure.caught':
        if (now.attached) answer({ kind: 'terminal' })
        now.open = null
        break
    }
  }
  return questions
}
