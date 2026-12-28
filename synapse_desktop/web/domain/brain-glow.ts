// Which entries of the brain glow after what happened in it, and for how long.

import type { BrainEvent } from '../../shared/brain.ts'

export const GLOW_MS = 3000

// How long an entry glows after something happened to it.
export interface Glow {
  // In milliseconds, as `Date.now()` counts them.
  until: number
  // The entry stopped a command, which glows red.
  stopped: boolean
}

// By the id of an entry.
export type Glows = ReadonlyMap<string, Glow>

const GLOWING: ReadonlySet<string> = new Set(['came_up', 'used', 'stopped'])
const CHANGES_NOTHING: ReadonlySet<string> = new Set(['asked', 'found_nothing', 'slept'])

// The same map when the event makes nothing glow. An entry that glows red stays red when it is used
// before that glow has ended.
export function glowsAfter(glows: Glows, event: BrainEvent, now: number): Glows {
  if (!GLOWING.has(event.event)) return glows
  const before = glows.get(event.id)
  const stillRed = before !== undefined && before.stopped && before.until > now
  const stopped = event.event === 'stopped' || stillRed
  return new Map(glows).set(event.id, { until: now + GLOW_MS, stopped })
}

// The same map when none has ended.
export function withoutOld(glows: Glows, now: number): Glows {
  const left = [...glows].filter(([, glow]) => glow.until > now)
  return left.length === glows.size ? glows : new Map(left)
}

// Whether the list has to be read again: all but asked, found_nothing and slept. So it is for an
// event this version does not know.
export function changesList(event: BrainEvent): boolean {
  return !CHANGES_NOTHING.has(event.event)
}
