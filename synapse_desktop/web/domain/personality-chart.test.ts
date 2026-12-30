import { describe, expect, it } from 'vitest'
import {
  chartRange,
  chartRows,
  nextMark,
  positionOf,
  rowText,
  ticksOf,
  type ChartRow,
} from './personality-chart.ts'
import type { Personality, Trait } from './personality.ts'

const at = (time: string) => Date.parse(time)
const planted = '2026-01-05T10:00:00Z'
const now = at('2026-01-25T10:00:00Z')

function trait(id: string, state: Trait['state'], more: Partial<Trait> = {}): Trait {
  return {
    id,
    text: `Text of ${id}.`,
    state,
    entered: '',
    sessions: 0,
    days: 0,
    lastShown: planted,
    sightings: [],
    spans: [],
    ...more,
  }
}

function personality(more: Partial<Personality> = {}): Personality {
  return {
    limits: { places: 12, sessions: 3, days: 3 },
    evict: 'oldest',
    nextToGo: null,
    seed: trait('p-seed', 'in', { spans: [{ from: planted, to: null }] }),
    traits: [],
    resets: [],
    ...more,
  }
}

const twice = trait('p-twice', 'in', {
  spans: [
    { from: '2026-01-07T10:00:00Z', to: '2026-01-10T10:00:00Z' },
    { from: '2026-01-20T10:00:00Z', to: null },
  ],
  sightings: [
    { at: '2026-01-06T10:00:00Z', harness: 'claude', session: 's1' },
    { at: '2026-01-07T10:00:00Z', harness: '', session: 'old one' },
  ],
})

describe('the range', () => {
  it('goes from the seed to now', () => {
    expect(chartRange(personality(), now)).toEqual({ start: at(planted), end: now })
  })

  it('is two weeks wide in the first days', () => {
    expect(chartRange(personality(), at('2026-01-08T10:00:00Z'))).toEqual({
      start: at(planted),
      end: at('2026-01-19T10:00:00Z'),
    })
  })

  it('begins with the first span of a seed that came back, and now when it cannot be read', () => {
    const seedWith = (from: string) =>
      trait('p-seed', 'in', {
        spans: [
          { from, to: planted },
          { from: planted, to: null },
        ],
      })
    const earlier = '2026-01-01T10:00:00Z'
    expect(chartRange(personality({ seed: seedWith(earlier) }), now).start).toBe(at(earlier))
    expect(chartRange(personality({ seed: seedWith('?') }), now).start).toBe(now)
  })

  it('begins with the first session a trait showed in when that is before the seed', () => {
    const shown = (...times: string[]) =>
      trait('p-early', 'on_the_way', {
        sightings: times.map((time) => ({ at: time, harness: 'claude', session: 's1' })),
      })
    const early = '2026-01-05T08:00:00Z'
    const traits = [shown('2026-01-06T10:00:00Z', early), shown('?')]
    expect(chartRange(personality({ traits }), now)).toEqual({ start: at(early), end: now })
  })
})

describe('the rows', () => {
  it('has the resets, the seed, and the traits by where they stand', () => {
    const traits = [
      trait('p-in', 'in'),
      trait('p-coming', 'on_the_way'),
      trait('p-gone', 'left'),
      trait('p-gone-before', 'left'),
    ]
    const rows = chartRows(personality({ traits, resets: [{ at: planted, to: null }] }), now)
    expect(rows.map(({ id, kind, name }) => [id, kind, name])).toEqual([
      ['resets', 'resets', 'Resets'],
      ['p-seed', 'seed', 'Seed'],
      ['p-in', 'in', 'Text of p-in.'],
      ['p-coming', 'on_the_way', 'Text of p-coming.'],
      ['p-gone', 'left', 'Text of p-gone.'],
      ['p-gone-before', 'left', 'Text of p-gone-before.'],
    ])
    expect(chartRows(personality(), now).map(({ kind }) => kind)).toEqual(['seed'])
  })

  it('has a bar for each span and a dot for each sighting, by time', () => {
    const row = chartRows(personality({ traits: [twice] }), now)[1]
    expect(row?.marks).toEqual([
      { kind: 'dot', at: at('2026-01-06T10:00:00Z'), label: 'claude, session s1, 2026-01-06' },
      {
        kind: 'bar',
        from: at('2026-01-07T10:00:00Z'),
        to: at('2026-01-10T10:00:00Z'),
        label: 'In the personality from 2026-01-07 to 2026-01-10',
      },
      { kind: 'dot', at: at('2026-01-07T10:00:00Z'), label: 'session old one, 2026-01-07' },
      {
        kind: 'bar',
        from: at('2026-01-20T10:00:00Z'),
        to: now,
        label: 'In the personality since 2026-01-20',
      },
    ])
  })

  it('says what each reset went back to', () => {
    const resets = [
      { at: '2026-01-08T10:00:00Z', to: null },
      { at: '2026-01-09T10:00:00Z', to: '2026-01-07' },
    ]
    expect(chartRows(personality({ resets }), now)[0]?.marks).toEqual([
      {
        kind: 'reset',
        at: at('2026-01-08T10:00:00Z'),
        label: 'Went back to the seed on 2026-01-08',
      },
      {
        kind: 'reset',
        at: at('2026-01-09T10:00:00Z'),
        label: 'Went back to the end of 2026-01-07 on 2026-01-09',
      },
    ])
  })

  it('leaves out times that cannot be read, and ends no bar before it begins', () => {
    const broken = trait('p-broken', 'in', {
      spans: [
        { from: '?', to: null },
        { from: planted, to: '?' },
        { from: '2026-01-26T10:00:00Z', to: null },
      ],
      sightings: [{ at: '', harness: 'claude', session: 's1' }],
    })
    const rows = chartRows(personality({ traits: [broken], resets: [{ at: '?', to: null }] }), now)
    const ahead = at('2026-01-26T10:00:00Z')
    expect(rows[0]?.marks).toEqual([])
    expect(rows[2]?.marks).toMatchObject([{ kind: 'bar', from: ahead, to: ahead }])
  })
})

describe('the scale', () => {
  it('gives a place in percent, never outside', () => {
    const range = { start: 100, end: 300 }
    expect([50, 100, 150, 300, 400].map((time) => positionOf(time, range))).toEqual([
      0, 0, 25, 100, 100,
    ])
    expect(positionOf(100, { start: 100, end: 100 })).toBe(0)
  })

  // A step is a number of days, so a leap year moves the day back by one.
  it.each([
    ['three days', '2026-01-08T10:00:00Z', ['2026-01-06', '2026-01-07', '2026-01-08']],
    ['20 days', '2026-01-25T10:00:00Z', ['2026-01-06', '2026-01-13', '2026-01-20']],
    [
      'three years',
      '2029-01-05T10:00:00Z',
      ['2026-01-06', '2027-01-06', '2028-01-06', '2029-01-05'],
    ],
    [
      'twelve years',
      '2038-01-05T10:00:00Z',
      ['2026-01-06', '2029-01-05', '2032-01-05', '2035-01-04', '2038-01-03'],
    ],
  ])('names at most five days in %s', (_, end, labels) => {
    const ticks = ticksOf({ start: at(planted), end: at(end) })
    expect(ticks.map(({ label }) => label)).toEqual(labels)
    expect(ticks.map((tick) => tick.at)).toEqual(labels.map(at))
  })
})

describe('a row as a sentence', () => {
  it('says the same as its marks', () => {
    const rows = chartRows(
      personality({
        traits: [twice, trait('p-coming', 'on_the_way')],
        resets: [{ at: '2026-01-08T10:00:00Z', to: null }],
      }),
      now,
    )
    expect(rows.map(rowText)).toEqual([
      'Resets: Went back to the seed on 2026-01-08.',
      'Seed: In the personality since 2026-01-05.',
      '"Text of p-twice.", in the personality: claude, session s1, 2026-01-06; ' +
        'In the personality from 2026-01-07 to 2026-01-10; session old one, 2026-01-07; ' +
        'In the personality since 2026-01-20.',
      '"Text of p-coming.", on the way.',
    ])
  })
})

describe('moving with the keys', () => {
  const row = (id: string, times: number[]): ChartRow => ({
    id,
    kind: 'in',
    name: id,
    marks: times.map((time) => ({ kind: 'dot', at: time, label: '' })),
  })
  const rows = [row('a', [10, 50, 90]), row('empty', []), row('b', [40, 80])]

  it.each([
    ['ArrowLeft', { row: 0, mark: 0 }],
    ['ArrowRight', { row: 0, mark: 2 }],
    ['Home', { row: 0, mark: 0 }],
    ['End', { row: 0, mark: 2 }],
    ['ArrowDown', { row: 2, mark: 0 }],
    ['ArrowUp', null],
    ['Enter', null],
  ])('%s from the middle of the first row', (key, place) => {
    expect(nextMark(rows, { row: 0, mark: 1 }, key)).toEqual(place)
  })

  it('goes up to the nearest mark, over a row without one', () => {
    expect(nextMark(rows, { row: 2, mark: 1 }, 'ArrowUp')).toEqual({ row: 0, mark: 2 })
  })

  it('stays at the ends', () => {
    expect(nextMark(rows, { row: 0, mark: 0 }, 'ArrowLeft')).toBeNull()
    expect(nextMark(rows, { row: 2, mark: 1 }, 'ArrowRight')).toBeNull()
    expect(nextMark(rows, { row: 2, mark: 1 }, 'ArrowDown')).toBeNull()
    expect(nextMark(rows, { row: 1, mark: 0 }, 'ArrowDown')).toBeNull()
  })
})
