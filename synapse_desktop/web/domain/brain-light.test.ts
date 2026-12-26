import { describe, expect, it } from 'vitest'
import type { BrainEvent } from '../../shared/brain.ts'
import type { BrainEntry } from './brain.ts'
import type { Happening } from './brain-day.ts'
import { GLOW_MS } from './brain-glow.ts'
import {
  FADE_MS,
  FLASH_MS,
  GOING_MS,
  lastLit,
  nextDrawIn,
  PULSE_MS,
  sceneAt,
  SLEEP_MS,
  subjectOf,
  WAVE_MS,
  type Known,
  type Look,
} from './brain-light.ts'
import { fakeEntry, fakeEvent } from './fake-brain.ts'

const T = Date.parse('2026-01-31T10:00:00Z')

const entry = (id: string, more: Partial<BrainEntry> = {}) =>
  fakeEntry(id, { made: '2026-01-31T10:00:00Z', ...more })

const STAND = entry('e-stand', { type: 'experience', kind: 'stand' })
const DECISION = entry('e-1', { type: 'experience', kind: 'decision' })

const knowing = (entries: readonly BrainEntry[], seen: Record<string, string> = {}): Known => ({
  entries,
  seen: new Map(Object.entries(seen)),
  forgotten: new Set(),
})
const KNOWN = knowing([entry('f-1'), entry('f-2'), DECISION, STAND])

const happened = (
  event: string,
  id = 'f-1',
  at = T,
  more: Partial<BrainEvent> = {},
): Happening => ({
  at,
  event: fakeEvent(event, { at: new Date(at).toISOString(), id, ...more }),
})

const look = (after: number, more: Partial<Look> = {}): Look => ({
  now: T + after,
  past: false,
  speed: 1,
  calm: false,
  ...more,
})

const DARK = { points: new Map(), gone: [], going: [], pulses: new Map(), wave: null, sleep: null }
const subject = (address: string, gone = false) => ({ address, topic: 'orchard', gone })

describe('what an event lights', () => {
  it.each([
    ['came_up', { glow: 0.6, flash: 0, stopped: false }],
    ['used', { glow: 1, flash: 1, stopped: false }],
    ['stopped', { glow: 1, flash: 0, stopped: true }],
    ['learned', { glow: 1, flash: 1, stopped: false }],
  ])('lights the point after %s', (event, light) => {
    const scene = sceneAt([happened(event)], KNOWN, look(0))
    expect(scene).toEqual({ ...DARK, points: new Map([['f-1', light]]) })
  })

  it.each(['asked', 'found_nothing'])('sends a wave over the map after %s', (event) => {
    const events = [happened(event, '')]
    expect(sceneAt(events, KNOWN, look(WAVE_MS / 4))).toEqual({ ...DARK, wave: 0.25 })
    expect(sceneAt(events, KNOWN, look(WAVE_MS))).toEqual(DARK)
  })

  it('lets the region pulse when it is written where the topic stands', () => {
    const events = [happened('remembered', 'e-stand')]
    const scene = sceneAt(events, KNOWN, look(PULSE_MS / 2))
    expect(scene).toEqual({ ...DARK, pulses: new Map([['orchard', 1]]) })
    expect(sceneAt(events, KNOWN, look(PULSE_MS))).toEqual(DARK)
  })

  it('lights another experience that was remembered like something learned', () => {
    const scene = sceneAt([happened('remembered', 'e-1')], KNOWN, look(0))
    expect(scene.points.get('e-1')).toEqual({ glow: 1, flash: 1, stopped: false })
    expect(scene.pulses.size).toBe(0)
  })

  it('waits a second for the list when it does not know what was remembered', () => {
    const events = [happened('remembered', 'e-new')]
    expect(sceneAt(events, KNOWN, look(999))).toEqual(DARK)
    expect([...sceneAt(events, KNOWN, look(1000)).pulses.keys()]).toEqual(['orchard'])
    const seen = knowing(KNOWN.entries, { 'e-new': 'stand:orchard' })
    expect([...sceneAt(events, seen, look(500)).pulses.keys()]).toEqual(['orchard'])
  })

  it('dims the map while the brain sleeps', () => {
    const events = [happened('slept', '')]
    expect(sceneAt(events, KNOWN, look(SLEEP_MS / 2))).toEqual({ ...DARK, sleep: 0.5 })
    expect(sceneAt(events, KNOWN, look(SLEEP_MS))).toEqual(DARK)
  })

  it('lets a joined one run into the other', () => {
    const events = [happened('joined', 'f-1', T, { other: 'f-3' })]
    expect(sceneAt(events, KNOWN, look(GOING_MS / 2))).toEqual({
      ...DARK,
      going: [{ subject: subject('f-3', true), into: 'f-1', progress: 0.5 }],
    })
    expect(sceneAt(events, KNOWN, look(GOING_MS))).toEqual(DARK)
  })

  it('lets a forgotten one fade out, without the light it had', () => {
    const events = [happened('used', 'f-1', T - 1), happened('forgotten')]
    expect(sceneAt(events, KNOWN, look(GOING_MS / 4))).toEqual({
      ...DARK,
      going: [{ subject: subject('f-1'), into: null, progress: 0.25 }],
    })
  })

  it('lets the old one of a correction fade out and lights the new one', () => {
    const events = [happened('corrected', 'f-3', T, { other: 'f-1' })]
    const scene = sceneAt(events, KNOWN, look(0))
    expect(scene.going).toEqual([{ subject: subject('f-3', true), into: null, progress: 0 }])
    expect([...scene.points]).toEqual([['f-1', { glow: 1, flash: 1, stopped: false }]])
  })

  it.each(['pinned', 'unpinned', 'cue_added', 'cue_dropped', 'linked', 'unlinked', 'new_word'])(
    'lights nothing after %s',
    (event) => {
      expect(sceneAt([happened(event)], KNOWN, look(0))).toEqual(DARK)
    },
  )

  it('lights nothing before it happened', () => {
    expect(sceneAt([happened('used')], KNOWN, look(-1))).toEqual(DARK)
  })
})

describe('the glow', () => {
  it('goes down to nothing in an hour', () => {
    const glowAfter = (event: string, after: number) =>
      sceneAt([happened(event)], KNOWN, look(after)).points.get('f-1')?.glow
    expect(glowAfter('used', FADE_MS / 2)).toBeCloseTo(0.5)
    expect(glowAfter('came_up', FADE_MS / 2)).toBeCloseTo(0.3)
    expect(glowAfter('used', FADE_MS)).toBeUndefined()
  })

  it('is that of the later event, in whatever order they come', () => {
    const events = [happened('came_up', 'f-1', T), happened('used', 'f-1', T - FADE_MS / 2)]
    expect(sceneAt(events, KNOWN, look(0)).points.get('f-1')?.glow).toBe(0.6)
  })

  it('stays red when a use follows within three seconds, and not after them', () => {
    const stoppedAfter = (after: number) =>
      sceneAt(
        [happened('stopped'), happened('used', 'f-1', T + after)],
        KNOWN,
        look(after),
      ).points.get('f-1')?.stopped
    expect(stoppedAfter(GLOW_MS - 1)).toBe(true)
    expect(stoppedAfter(GLOW_MS)).toBe(false)
  })

  it('goes on faintly to the linked points, in both directions and no further', () => {
    const known = knowing([
      entry('f-1', { links: ['f-2', 'f-gone'] }),
      entry('f-2', { links: ['f-3'] }),
      entry('f-3'),
    ])
    const lit = (id: string) => [...sceneAt([happened('used', id)], known, look(0)).points]
    const faint = { glow: 0.35, flash: 0, stopped: false }
    const bright = { glow: 1, flash: 1, stopped: false }
    expect(lit('f-1')).toEqual([
      ['f-1', bright],
      ['f-2', faint],
    ])
    expect(lit('f-2')).toEqual([
      ['f-2', bright],
      ['f-1', faint],
      ['f-3', faint],
    ])
  })

  it('leaves a linked point that glows more by itself as it is', () => {
    const known = knowing([entry('f-1', { links: ['f-2'] }), entry('f-2')])
    const events = [happened('used'), happened('came_up', 'f-2')]
    expect(sceneAt(events, known, look(0)).points.get('f-2')?.glow).toBe(0.6)
  })
})

describe('speed and calm', () => {
  it('makes the short effects last longer while the day plays, and not the glow', () => {
    const playing = { past: true, speed: 1000 }
    const used = sceneAt([happened('used')], KNOWN, look((FLASH_MS * 1000) / 2, playing))
    expect(used.points.get('f-1')?.flash).toBeCloseTo(0.5)
    expect(used.points.get('f-1')?.glow).toBeCloseTo(1 - 600_000 / FADE_MS)
    // Longer than the hour of a glow.
    const slept = sceneAt([happened('slept', '')], KNOWN, look((SLEEP_MS * 1000) / 2, playing))
    expect(slept.sleep).toBeCloseTo(0.5)
  })

  it('only glows and dims when less motion is asked for', () => {
    const events = [
      happened('used'),
      happened('asked', ''),
      happened('remembered', 'e-stand'),
      happened('forgotten', 'f-2'),
      happened('slept', ''),
    ]
    expect(sceneAt(events, KNOWN, look(1000, { calm: true }))).toEqual({
      ...DARK,
      points: new Map([['f-1', { glow: 1 - 1000 / FADE_MS, flash: 0, stopped: false }]]),
      sleep: 0,
    })
  })
})

describe('subjectOf', () => {
  it('knows what is held, under the topic it has now', () => {
    expect(subjectOf('f-1', 'before', [], KNOWN)).toEqual(subject('f-1'))
    expect(subjectOf('e-stand', 'orchard', [], KNOWN)).toEqual(subject('stand:orchard'))
  })

  it('knows the address of what it has seen', () => {
    const known = knowing([STAND], { 'e-old': 'stand:orchard', 'e-2': 'e-2' })
    expect(subjectOf('e-old', 'orchard', [], known)).toEqual(subject('stand:orchard'))
    expect(subjectOf('e-2', 'orchard', [], known)).toEqual(subject('e-2', true))
  })

  it('takes another experience for an earlier version of where its topic stands', () => {
    expect(subjectOf('e-old', 'orchard', [], KNOWN)).toEqual(subject('stand:orchard'))
    expect(subjectOf('e-old', 'orchard', [], knowing([]))).toEqual(subject('stand:orchard', true))
  })

  it('takes one that was forgotten, and any other fragment, for itself', () => {
    const events = [happened('forgotten', 'e-old')]
    expect(subjectOf('e-old', 'orchard', events, KNOWN)).toEqual(subject('e-old', true))
    expect(subjectOf('f-old', 'orchard', [], KNOWN)).toEqual(subject('f-old', true))
  })

  it('takes one that was forgotten after the shown day for itself', () => {
    const known = { ...KNOWN, forgotten: new Set(['e-old']) }
    expect(subjectOf('e-old', 'orchard', [], known)).toEqual(subject('e-old', true))
    const scene = sceneAt([happened('used', 'e-old')], known, look(0, { past: true }))
    expect(scene.gone).toEqual([subject('e-old', true)])
    expect([...scene.points.keys()]).toEqual(['e-old'])
  })
})

describe('what is gone', () => {
  const events = [happened('used', 'f-old'), happened('forgotten', 'f-old', T + 60_000)]

  it('shows in the past until it was forgotten', () => {
    const before = sceneAt(events, KNOWN, look(30_000, { past: true }))
    expect(before.gone).toEqual([subject('f-old', true)])
    expect(before.points.has('f-old')).toBe(true)
    const after = sceneAt(events, KNOWN, look(60_000, { past: true }))
    expect(after.gone).toEqual([])
    expect(after.points.size).toBe(0)
  })

  it('shows in the past until it was joined', () => {
    const joined = [
      happened('used', 'f-old'),
      happened('joined', 'f-1', T + 1000, { other: 'f-old' }),
    ]
    expect(sceneAt(joined, KNOWN, look(999, { past: true })).gone).toHaveLength(1)
    expect(sceneAt(joined, KNOWN, look(1000, { past: true })).gone).toEqual([])
  })

  it('has no light now', () => {
    expect(sceneAt(events, KNOWN, look(30_000))).toEqual(DARK)
  })

  it('lights only the region when it said where the topic stands', () => {
    const scene = sceneAt(
      [happened('used', 'e-old')],
      knowing([]),
      look(PULSE_MS / 2, { past: true }),
    )
    expect(scene).toEqual({ ...DARK, pulses: new Map([['orchard', 1]]) })
  })
})

describe('nextDrawIn', () => {
  it.each([
    ['used', FLASH_MS],
    ['learned', FLASH_MS],
    ['asked', WAVE_MS],
    ['remembered', PULSE_MS],
    ['joined', GOING_MS],
    ['forgotten', GOING_MS],
    ['slept', SLEEP_MS],
  ])('asks for the next frame while the effect of %s lasts', (event, length) => {
    const events = [happened(event)]
    expect(nextDrawIn(events, look(length - 1))).toBe(0)
    expect(nextDrawIn(events, look(length))).not.toBe(0)
    expect(nextDrawIn(events, look(length, { past: true, speed: 2 }))).toBe(0)
  })

  it('asks for one each five seconds while only a glow fades, and then for none', () => {
    const events = [happened('used')]
    expect(nextDrawIn(events, look(FLASH_MS))).toBe(5000)
    expect(nextDrawIn(events, look(FADE_MS - 1))).toBe(5000)
    expect(nextDrawIn(events, look(FADE_MS))).toBeNull()
    expect(nextDrawIn([], look(0))).toBeNull()
  })

  it('asks for frames while a region can pulse for an experience', () => {
    expect(nextDrawIn([happened('came_up', 'e-old')], look(PULSE_MS - 1))).toBe(0)
  })

  it('has no short effects but the sleep when less motion is asked for', () => {
    expect(nextDrawIn([happened('used')], look(0, { calm: true }))).toBe(5000)
    expect(nextDrawIn([happened('asked')], look(0, { calm: true }))).toBeNull()
    expect(nextDrawIn([happened('slept')], look(0, { calm: true }))).toBe(0)
  })

  it('asks for none at a time that stands still', () => {
    expect(nextDrawIn([happened('used')], look(0, { past: true }))).toBeNull()
  })
})

describe('lastLit', () => {
  const events = [
    happened('came_up', 'f-1', T),
    happened('stopped', 'f-2', T + 1000),
    happened('learned', 'f-3', T + 2000),
    happened('used', 'f-1', T + 3000),
  ]

  it('is the last that came up, was used or stopped a command', () => {
    expect(lastLit(events, T + 5000)).toBe(events[3])
  })

  it('is the last one up to a time in the past', () => {
    expect(lastLit(events, T + 2500)).toBe(events[1])
    expect(lastLit(events, T - 1)).toBeNull()
  })
})

describe('an intention', () => {
  const INTENTION = entry('i-1', { type: 'intention' })
  const known = knowing([INTENTION, DECISION])
  const done = (other: string) => [happened('done', 'i-1', T, { other })]

  it('runs into the experience it became, which lights', () => {
    const scene = sceneAt(done('e-1'), known, look(GOING_MS / 2))
    expect(scene.going).toEqual([{ subject: subject('i-1'), into: 'e-1', progress: 0.5 }])
    expect([...scene.points.keys()]).toEqual(['e-1'])
    expect(sceneAt(done('e-1'), known, look(0)).points.get('e-1')?.flash).toBe(1)
  })

  it('moves to the experience also before the list has it', () => {
    const scene = sceneAt(done('e-new'), known, look(0))
    expect(scene.going).toMatchObject([{ into: 'e-new' }])
    expect(scene.points.size).toBe(0)
    expect(scene.pulses.size).toBe(0)
  })

  it('fades out when it is done without an experience', () => {
    const scene = sceneAt(done(''), known, look(0))
    expect(scene.going).toMatchObject([{ subject: { address: 'i-1' }, into: null }])
    expect(scene.points.size).toBe(0)
  })

  it('is drawn again while it moves and while the experience fades', () => {
    expect(nextDrawIn(done(''), look(GOING_MS - 1))).toBe(0)
    expect(nextDrawIn(done('e-1'), look(GOING_MS))).toBeGreaterThan(0)
  })

  it.each([
    ['remembered', { glow: 1, flash: 1, stopped: false }],
    ['stopped', { glow: 1, flash: 0, stopped: true }],
  ])('lights like other entries after %s', (event, light) => {
    const scene = sceneAt([happened(event, 'i-1')], known, look(0))
    expect(scene.points).toEqual(new Map([['i-1', light]]))
  })

  it('fades out when it is forgotten', () => {
    const scene = sceneAt([happened('forgotten', 'i-1')], known, look(0))
    expect(scene.going).toMatchObject([{ subject: { address: 'i-1' }, into: null }])
  })
})
