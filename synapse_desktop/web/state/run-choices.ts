// Run choices that more than one place of the app sends with, kept by key for the life of the page:
// the review of a note is sent from the Outline sidebar and from the note page.

import type { Harness } from '../../shared/transport.ts'

// The harness, model and effort picked for an agent run.
export interface ChosenRun {
  // Each is null while it is the default.
  harness: Harness | null
  model: string | null
  effort: string | null
}

export const NO_CHOICE: ChosenRun = { harness: null, model: null, effort: null }

const chosen = new Map<string, ChosenRun>()
const listeners = new Set<() => void>()

// The choice kept under `key`.
export function chosenRunOf(key: string): ChosenRun {
  return chosen.get(key) ?? NO_CHOICE
}

// Changes part of a choice, and tells the listeners.
export function chooseRun(key: string, change: Partial<ChosenRun>): void {
  chosen.set(key, { ...chosenRunOf(key), ...change })
  for (const listener of listeners) listener()
}

// Calls `listener` after a choice changes, until the answer is called.
export function onRunChoiceChange(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}
