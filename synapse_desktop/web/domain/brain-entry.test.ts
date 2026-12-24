import { describe, expect, it } from 'vitest'
import { certaintyText, factsOf, whyNoForget, whyNoPin, wokenText } from './brain-entry.ts'
import type { BrainEntry } from './brain.ts'

const entry = (more: Partial<BrainEntry> = {}): BrainEntry => ({
  id: 'f-00000001',
  type: 'fragment',
  text: 'Never prune the plums in winter.',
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
  cues: [],
  links: [],
  uses: 0,
  lastUsed: '',
  lastWoken: null,
  certainty: { level: 'sure', why: '' },
  ...more,
})

describe('certaintyText', () => {
  it.each([
    ['sure', '', null, 'Sure'],
    ['check_first', 'learned once', null, 'Check first (learned once)'],
    ['guess', 'from a dream', null, 'A guess (from a dream)'],
    ['rule', '', 'warn', 'A rule, take care'],
    ['rule', '', 'ask', 'A rule, ask before you break it'],
    ['a new level', '', null, 'a new level'],
  ])('says %s with the reason "%s" and the severity %s', (level, why, severity, text) => {
    expect(certaintyText(entry({ certainty: { level, why }, severity }))).toBe(text)
  })
})

describe('factsOf', () => {
  it('has nothing for an entry with none', () => {
    expect(factsOf(entry())).toEqual([])
  })

  it('names all that hold', () => {
    expect(factsOf(entry({ private: true, pinned: true, guess: true, foreign: true }))).toEqual([
      'private',
      'pinned',
      'a guess',
      'from text others wrote',
    ])
  })
})

describe('wokenText', () => {
  // Without a zone, so in local time, as the page shows it.
  const at = new Date('2026-01-06T09:00:00').toISOString()
  const now = new Date('2026-01-06T12:00:00')

  it('names the cue and the time', () => {
    expect(wokenText(entry({ lastWoken: { at, cue: 'plum winter' } }), now)).toBe(
      '“plum winter”, 6 Jan 09:00 (3 hours ago)',
    )
  })

  it('gives the time alone without a cue', () => {
    expect(wokenText(entry({ lastWoken: { at, cue: '' } }), now)).toBe('6 Jan 09:00 (3 hours ago)')
  })

  it('says that nothing woke it', () => {
    expect(wokenText(entry(), now)).toBe('Nothing yet')
  })
})

describe('whyNoPin', () => {
  it('lets a fragment be pinned', () => {
    expect(whyNoPin(entry())).toBeNull()
  })

  it('refuses a fragment from text others wrote', () => {
    expect(whyNoPin(entry({ foreign: true }))).toContain('others wrote')
  })

  it('lets any pin be taken away', () => {
    expect(whyNoPin(entry({ foreign: true, pinned: true }))).toBeNull()
  })

  it('refuses an experience', () => {
    expect(whyNoPin(entry({ type: 'experience' }))).toContain('Only a fragment')
  })
})

describe('whyNoForget', () => {
  it('refuses a pinned entry only', () => {
    expect(whyNoForget(entry({ pinned: true }))).toContain('Unpin it')
    expect(whyNoForget(entry())).toBeNull()
    expect(whyNoForget(entry({ type: 'experience' }))).toBeNull()
  })
})
