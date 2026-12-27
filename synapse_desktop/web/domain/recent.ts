// The notes opened in the app lately with their ids, kept in the browser so that a tab whose note
// was renamed still finds it after a restart. What the browser keeps is only a
// convenience: when it cannot be read or written there is simply nothing.

const KEY = 'synapse-desktop.recent-notes'
const KEPT = 12

// The part of the browser storage that is used.
export interface Memory {
  getItem(key: string): string | null
  setItem(key: string, value: string): void
}

function storage(): Memory | null {
  try {
    return globalThis.localStorage
  } catch {
    return null
  }
}

// A note that was opened lately.
export interface Opened {
  path: string
  // Null for a note without an id, and for one kept by an earlier version.
  id: string | null
}

// An entry as it was kept. An earlier version kept the path alone.
function openedOf(item: unknown): Opened[] {
  if (typeof item === 'string') return [{ path: item, id: null }]
  if (typeof item !== 'object' || item === null) return []
  const { path, id } = item as Record<string, unknown>
  return typeof path === 'string' ? [{ path, id: typeof id === 'string' ? id : null }] : []
}

// The notes opened lately, newest first.
export function recentlyOpened(limit: number, memory: Memory | null = storage()): Opened[] {
  try {
    const parsed: unknown = JSON.parse(memory?.getItem(KEY) ?? '[]')
    return Array.isArray(parsed) ? parsed.flatMap(openedOf).slice(0, limit) : []
  } catch {
    return []
  }
}

// Notes that a note was opened, ahead of the others and once: a note with the same id is the same
// note under the path it had before.
export function recordOpened(note: Opened, memory: Memory | null = storage()): void {
  const others = recentlyOpened(KEPT, memory).filter(
    (other) => other.path !== note.path && (note.id === null || other.id !== note.id),
  )
  keepOpened([note, ...others], memory)
}

// Puts what is there now in place of what was kept.
export function keepOpened(notes: readonly Opened[], memory: Memory | null = storage()): void {
  try {
    memory?.setItem(KEY, JSON.stringify(notes.slice(0, KEPT)))
  } catch {
    // Nothing is kept, and nothing else is the worse for it.
  }
}
