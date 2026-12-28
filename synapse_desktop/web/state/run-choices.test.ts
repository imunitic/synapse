import { describe, expect, it, vi } from 'vitest'
import { chooseRun, chosenRunOf, NO_CHOICE, onRunChoiceChange } from './run-choices.ts'

describe('shared run choices', () => {
  it('keeps each key its own choice, changed part by part, and says when one changes', () => {
    const listener = vi.fn()
    const stop = onRunChoiceChange(listener)
    chooseRun('a', { harness: 'Codex' })
    chooseRun('a', { model: 'one' })
    expect(chosenRunOf('a')).toEqual({ harness: 'Codex', model: 'one', effort: null })
    expect(chosenRunOf('b')).toEqual(NO_CHOICE)
    expect(listener).toHaveBeenCalledTimes(2)
    stop()
    chooseRun('a', { effort: 'high' })
    expect(listener).toHaveBeenCalledTimes(2)
  })
})
