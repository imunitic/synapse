import { describe, expect, it } from 'vitest'
import type { BrainEvent } from '../../shared/brain.ts'
import { changesList, GLOW_MS, glowsAfter, withoutOld, type Glows } from './brain-glow.ts'

const happened = (event: string, id = 'f-1'): BrainEvent => ({
  at: '2026-01-31T15:09:26+01:00',
  topic: 'orchard',
  harness: 'claude',
  session: 'session-1',
  event,
  id,
  other: '',
  cue: '',
  query: '',
})

const NONE: Glows = new Map()

describe('glowsAfter', () => {
  it.each(['came_up', 'used'])('lets an entry glow that %s', (event) => {
    const glows = glowsAfter(NONE, happened(event), 1000)
    expect([...glows]).toEqual([['f-1', { until: 1000 + GLOW_MS, stopped: false }]])
  })

  it('marks an entry that stopped a command', () => {
    const glows = glowsAfter(NONE, happened('stopped'), 1000)
    expect(glows.get('f-1')).toEqual({ until: 1000 + GLOW_MS, stopped: true })
  })

  it.each(['asked', 'found_nothing', 'learned', 'forgotten', 'pinned', 'slept', 'something_new'])(
    'keeps the same glows after %s',
    (event) => {
      const glows = glowsAfter(NONE, happened('used'), 1000)
      expect(glowsAfter(glows, happened(event), 2000)).toBe(glows)
    },
  )

  it('makes the glow last from a later event on', () => {
    const glows = glowsAfter(glowsAfter(NONE, happened('came_up'), 1000), happened('used'), 3000)
    expect(glows.get('f-1')).toEqual({ until: 3000 + GLOW_MS, stopped: false })
  })

  it('keeps a stop red when a use follows within its three seconds', () => {
    const stopped = glowsAfter(NONE, happened('stopped'), 1000)
    const glows = glowsAfter(stopped, happened('used'), 1000 + GLOW_MS - 1)
    expect(glows.get('f-1')).toEqual({ until: 1000 + 2 * GLOW_MS - 1, stopped: true })
  })

  it('does not keep a stop red once its three seconds are over', () => {
    const stopped = glowsAfter(NONE, happened('stopped'), 1000)
    const glows = glowsAfter(stopped, happened('used'), 1000 + GLOW_MS)
    expect(glows.get('f-1')?.stopped).toBe(false)
  })

  it('turns a glow red when a stop follows', () => {
    const used = glowsAfter(NONE, happened('used'), 1000)
    expect(glowsAfter(used, happened('stopped'), 1500).get('f-1')?.stopped).toBe(true)
  })

  it('lets several entries glow, each for itself, and leaves the map it was given alone', () => {
    const first = glowsAfter(NONE, happened('stopped', 'f-1'), 1000)
    const both = glowsAfter(first, happened('came_up', 'e-2'), 2000)
    expect([...both]).toEqual([
      ['f-1', { until: 1000 + GLOW_MS, stopped: true }],
      ['e-2', { until: 2000 + GLOW_MS, stopped: false }],
    ])
    expect(first.size).toBe(1)
  })
})

describe('withoutOld', () => {
  const glows: Glows = new Map([
    ['f-1', { until: 4000, stopped: false }],
    ['f-2', { until: 5000, stopped: true }],
  ])

  it('takes out what has ended', () => {
    expect([...withoutOld(glows, 4000).keys()]).toEqual(['f-2'])
    expect(withoutOld(glows, 5000).size).toBe(0)
  })

  it('gives the same glows when none has ended', () => {
    expect(withoutOld(glows, 3999)).toBe(glows)
  })
})

describe('changesList', () => {
  it.each(['asked', 'found_nothing', 'slept'])('is false for %s', (event) => {
    expect(changesList(happened(event))).toBe(false)
  })

  it.each([
    'came_up',
    'used',
    'stopped',
    'learned',
    'corrected',
    'remembered',
    'forgotten',
    'pinned',
    'unpinned',
    'cue_added',
    'cue_dropped',
    'joined',
    'linked',
    'unlinked',
    'something_new',
  ])('is true for %s', (event) => {
    expect(changesList(happened(event))).toBe(true)
  })
})
