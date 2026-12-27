// Where the documentation has been: the places gone through while the app runs, which back and
// forward walk, and the last one, kept in the browser so that the documentation opens where it was
// left.

import { FIRST_PAGE, type Docs } from './docs.ts'
import type { Memory } from './recent.ts'

const KEY = 'synapse-desktop.docs-place'

// A page of the documentation and how far down it is scrolled.
export interface DocsPlace {
  path: string
  scroll: number
}

// The places gone through, oldest first, and the one that shows.
export interface DocsHistory {
  places: readonly DocsPlace[]
  at: number
}

// The place that shows.
export function currentPlace({ places, at }: DocsHistory): DocsPlace {
  return places[at] ?? { path: FIRST_PAGE, scroll: 0 }
}

// Goes on to the top of a page, which drops the places forward of the one that showed.
export function visit({ places, at }: DocsHistory, path: string): DocsHistory {
  return { places: [...places.slice(0, at + 1), { path, scroll: 0 }], at: at + 1 }
}

// The place before the one that shows, or the history as it is where there is none.
export function back(history: DocsHistory): DocsHistory {
  return history.at > 0 ? { ...history, at: history.at - 1 } : history
}

// The place after the one that shows, or the history as it is where there is none.
export function forward(history: DocsHistory): DocsHistory {
  return history.at < history.places.length - 1 ? { ...history, at: history.at + 1 } : history
}

// Notes how far down the place that shows is scrolled.
export function scrolled(history: DocsHistory, scroll: number): DocsHistory {
  const place = { ...currentPlace(history), scroll }
  return { ...history, places: history.places.map((p, i) => (i === history.at ? place : p)) }
}

function storage(): Memory | null {
  try {
    return globalThis.localStorage
  } catch {
    return null
  }
}

// The history a run of the app starts with: the place the documentation was left at, or the top of
// the first page where none is kept or its page is not in this documentation.
export function startHistory(docs: Docs, memory: Memory | null = storage()): DocsHistory {
  const first = { places: [{ path: FIRST_PAGE, scroll: 0 }], at: 0 }
  try {
    const kept: unknown = JSON.parse(memory?.getItem(KEY) ?? 'null')
    if (typeof kept !== 'object' || kept === null) return first
    const { path, scroll } = kept as Record<string, unknown>
    if (typeof path !== 'string' || !docs.pages.has(path)) return first
    return { places: [{ path, scroll: typeof scroll === 'number' ? scroll : 0 }], at: 0 }
  } catch {
    return first
  }
}

// Keeps the place that shows for the next run of the app.
export function keepPlace(history: DocsHistory, memory: Memory | null = storage()): void {
  try {
    memory?.setItem(KEY, JSON.stringify(currentPlace(history)))
  } catch {
    // The place lasts only as long as the app runs.
  }
}
