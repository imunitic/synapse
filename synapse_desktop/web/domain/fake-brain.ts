// Entries and events of an invented brain for tests.

import type { BrainEvent } from '../../shared/brain.ts'
import type { BrainEntry } from './brain.ts'

// A brain entry for tests, with the given fields over plain ones.
export function fakeEntry(id: string, more: Partial<BrainEntry> = {}): BrainEntry {
  return {
    id,
    type: 'fragment',
    text: `The text of ${id}`,
    topic: 'orchard',
    matter: '',
    kind: '',
    private: false,
    pinned: false,
    severity: null,
    guess: false,
    foreign: false,
    source: '',
    title: '',
    made: '',
    changed: '',
    firstDay: '',
    lastDay: '',
    command: '',
    cues: [],
    links: [],
    uses: 0,
    lastUsed: '',
    lastWoken: null,
    certainty: { level: 'sure', why: '' },
    ...more,
  }
}

// A brain event for tests, with the given fields over plain ones.
export function fakeEvent(event: string, more: Partial<BrainEvent> = {}): BrainEvent {
  return {
    at: '2026-01-31T10:00:00Z',
    topic: 'orchard',
    harness: 'claude',
    session: 'session-1',
    event,
    id: 'f-1',
    other: '',
    cue: '',
    query: '',
    ...more,
  }
}
