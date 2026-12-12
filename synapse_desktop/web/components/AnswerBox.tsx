// The box under a run's conversation where a person answers a run without a terminal that waits:
// the question a step asked, or the result of a step at an edge marked Ask. The answer is sent
// with `synapse-pipeline answer`; "Open in terminal" opens the step's session in a terminal
// instead. The box goes away once the record no longer waits.

import { useState } from 'react'
import { transport } from '../transport/index.ts'

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

export function AnswerBox({
  executionId,
  wait,
  onOpenInTerminal,
}: {
  executionId: string
  wait: { kind: 'question' | 'edge'; text: string }
  onOpenInTerminal: () => void
}) {
  const [text, setText] = useState('')
  const [sending, setSending] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const isEdge = wait.kind === 'edge'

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
    <section className="review-bar" aria-label={isEdge ? 'Answer the edge' : 'Answer the question'}>
      <p className="small">
        <strong>{isEdge ? 'The step is done and waits before its edge.' : 'The step asks:'}</strong>
      </p>
      <p className="review-text">{wait.text}</p>
      <textarea
        className="diff-comment-text"
        aria-label={isEdge ? 'Instructions for the step' : 'Your answer'}
        rows={3}
        value={text}
        disabled={sending}
        onChange={(event) => setText(event.target.value)}
      />
      <span className="diff-comment-actions">
        <button
          className="secondary"
          disabled={sending || text.trim() === ''}
          onClick={() => void send({ text: text.trim() })}
        >
          Send
        </button>
        {isEdge && (
          <button
            className="secondary"
            disabled={sending}
            onClick={() => void send({ take: true })}
          >
            Take the edge
          </button>
        )}
        <button className="secondary" disabled={sending} onClick={onOpenInTerminal}>
          Open in terminal
        </button>
      </span>
      {error !== null && (
        <p className="error small" role="alert">
          {error}
        </p>
      )}
    </section>
  )
}
