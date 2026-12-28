// The words of the page that shows one entry of the brain.

import type { BrainEntry } from './brain.ts'
import { formatStartTime, timeAgo } from './format.ts'

function levelText(entry: BrainEntry): string {
  switch (entry.certainty.level) {
    case 'rule':
      return entry.severity === 'ask' ? 'A rule, ask before you break it' : 'A rule, take care'
    case 'guess':
      return 'A guess'
    case 'check_first':
      return 'Check first'
    case 'sure':
      return 'Sure'
    // A level this version does not know.
    default:
      return entry.certainty.level
  }
}

// How sure the brain is of the entry, and why.
export function certaintyText(entry: BrainEntry): string {
  const { why } = entry.certainty
  return why === '' ? levelText(entry) : `${levelText(entry)} (${why})`
}

// The short words said of an entry, such as that it is pinned.
export function factsOf(entry: BrainEntry): string[] {
  return [
    entry.private ? 'private' : '',
    entry.pinned ? 'pinned' : '',
    entry.guess ? 'a guess' : '',
    entry.foreign ? 'from text others wrote' : '',
  ].filter(Boolean)
}

// What woke the entry last, and when.
export function wokenText(entry: BrainEntry, now: Date): string {
  if (entry.lastWoken === null) return 'Nothing yet'
  const { at, cue } = entry.lastWoken
  const time = `${formatStartTime(at)} (${timeAgo(at, now)})`
  return cue === '' ? time : `“${cue}”, ${time}`
}

// When an intention is due, or null for what is no intention.
export function dueText(entry: BrainEntry): string | null {
  if (entry.type !== 'intention') return null
  const conditions = [
    entry.firstDay === '' ? '' : `from ${entry.firstDay}`,
    entry.lastDay === '' ? '' : `until ${entry.lastDay}`,
    entry.command === '' ? '' : `before ${entry.command}`,
  ].filter(Boolean)
  return conditions.length === 0 ? 'Any day' : conditions.join(', ')
}

// Why the button is off, or null when it can be pressed. A pin can always be taken away.
export function whyNoPin(entry: BrainEntry): string | null {
  if (entry.type !== 'fragment') return 'Only a fragment can be pinned.'
  if (entry.foreign && !entry.pinned) return 'It is from text others wrote and cannot be pinned.'
  return null
}

// Why the entry cannot be forgotten; null when it can.
export function whyNoForget(entry: BrainEntry): string | null {
  return entry.pinned ? 'It is pinned. Unpin it to forget it.' : null
}
