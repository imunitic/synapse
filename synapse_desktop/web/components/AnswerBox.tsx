// The box under a run's conversation where a person answers a run without a terminal that waits:
// the question a step asked, the result of a step at an edge marked Ask, a command that runs very
// long, or more steps than the run may take. The answer is sent with `synapse-pipeline answer`;
// "Open in terminal" opens the step's session in a terminal instead, where no program of the run
// has it open. The box goes away once the record no longer waits.

import { useState } from 'react'
import type { WaitKind } from '../domain/executions.ts'
import { transport } from '../transport/index.ts'

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// What the box says and offers for each kind of wait. `text` labels the text box and `take` the
// button that answers without a text; either is null when the wait has no such answer.
const WAITS: Record<
  WaitKind,
  { label: string; title: string; text: string | null; take: string | null; terminal: boolean }
> = {
  question: {
    label: 'Answer the question',
    title: 'The step asks:',
    text: 'Your answer',
    take: null,
    terminal: true,
  },
  edge: {
    label: 'Answer the edge',
    title: 'The step is done and waits before its edge.',
    text: 'Instructions for the step',
    take: 'Take the edge',
    terminal: true,
  },
  command: {
    label: 'Answer about the command',
    title: 'The step is still running and has printed nothing for a long time.',
    text: 'What the agent should do instead',
    take: 'Wait longer',
    terminal: false,
  },
  steps: {
    label: 'Answer about the steps',
    title: 'The run has reached its limit of steps.',
    text: null,
    take: 'Allow more steps',
    terminal: false,
  },
}

// What a waiting run asks, with the ways to answer it: by text, or by taking it over in a terminal.
export function AnswerBox({
  executionId,
  wait,
  onOpenInTerminal,
}: {
  executionId: string
  wait: { kind: WaitKind; text: string }
  onOpenInTerminal: () => void
}) {
  const [text, setText] = useState('')
  const [sending, setSending] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const offer = WAITS[wait.kind]

  async function send(answer: { text: string } | { take: true }) {
    setSending(true)
    setError(null)
    try {
      await transport.answerRun(executionId, answer)
      setText('')
    } catch (failure) {
      setError(messageOf(failure))
    } finally {
      setSending(false)
    }
  }

  return (
    <section className="review-bar" aria-label={offer.label}>
      <p className="small">
        <strong>{offer.title}</strong>
      </p>
      <p className="review-text">{wait.text}</p>
      {offer.text !== null && (
        <textarea
          className="diff-comment-text"
          aria-label={offer.text}
          rows={3}
          value={text}
          disabled={sending}
          onChange={(event) => setText(event.target.value)}
        />
      )}
      <span className="diff-comment-actions">
        {offer.text !== null && (
          <button
            className="secondary"
            disabled={sending || text.trim() === ''}
            onClick={() => void send({ text: text.trim() })}
          >
            Send
          </button>
        )}
        {offer.take !== null && (
          <button
            className="secondary"
            disabled={sending}
            onClick={() => void send({ take: true })}
          >
            {offer.take}
          </button>
        )}
        {offer.terminal && (
          <button className="secondary" disabled={sending} onClick={onOpenInTerminal}>
            Open in terminal
          </button>
        )}
      </span>
      {error !== null && (
        <p className="error small" role="alert">
          {error}
        </p>
      )}
    </section>
  )
}
