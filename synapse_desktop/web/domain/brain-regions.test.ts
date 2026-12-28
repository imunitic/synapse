import { describe, expect, it } from 'vitest'
import {
  assignPlaces,
  readPlaces,
  regionOfTopic,
  writePlaces,
  type Places,
} from './brain-regions.ts'
import { fakeEntry } from './fake-brain.ts'

let made = 0

const entry = (topic: string, day: number) =>
  fakeEntry(`f-${(made += 1)}`, {
    topic,
    made: `2026-01-${String(day).padStart(2, '0')}T10:00:00Z`,
  })

// Topics with so many entries each, which appeared on the days 1, 2, 3 and so on.
const holding = (counts: Record<string, number>) =>
  Object.entries(counts).flatMap(([topic, count], i) =>
    Array.from({ length: count }, () => entry(topic, i + 1)),
  )

const SEVEN = { a: 2, b: 2, c: 2, d: 2, e: 2, f: 2, g: 2 }

describe('assignPlaces', () => {
  it('gives the lowest places in the order in which the topics appeared, then by name', () => {
    const entries = [entry('late', 9), entry('b', 3), entry('a', 3), entry('late', 1), entry('', 1)]
    expect(assignPlaces({}, entries)).toEqual({ 'topic:late': 0, 'topic:a': 1, 'topic:b': 2 })
  })

  it('puts topics whose time is not known last', () => {
    const entries = [{ ...entry('a', 1), made: '' }, entry('b', 1)]
    expect(assignPlaces({}, entries)).toEqual({ 'topic:b': 0, 'topic:a': 1 })
  })

  it('gives each of seven topics a place of its own', () => {
    const places = assignPlaces({}, holding(SEVEN))
    expect(Object.values(places)).toEqual([0, 1, 2, 3, 4, 5, 6])
    expect(places).not.toHaveProperty('others')
  })

  it('lets the smallest two share one place when an eighth topic comes', () => {
    const before = assignPlaces({}, holding(SEVEN))
    const after = assignPlaces(before, holding({ ...SEVEN, c: 1, h: 1 }))
    const { 'topic:c': freed, ...kept } = before
    expect(after).toEqual({ ...kept, others: freed })
  })

  it('keeps the topic that has a place already at the same number', () => {
    const before = { 'topic:h': 3 }
    const after = assignPlaces(before, holding({ ...SEVEN, h: 2 }))
    expect(after).toMatchObject({ 'topic:h': 3, 'topic:a': 0, others: 6 })
    expect(after).not.toHaveProperty('topic:f')
  })

  it('takes a topic that grew out of the others, and keeps every other place', () => {
    const before = assignPlaces({}, holding({ ...SEVEN, h: 1 }))
    expect(before).not.toHaveProperty('topic:g')
    const after = assignPlaces(before, holding({ ...SEVEN, b: 1, g: 5, h: 1 }))
    const { 'topic:b': freed, ...kept } = before
    expect(after).toEqual({ ...kept, 'topic:g': freed })
  })

  it('frees the place of a topic that holds nothing any more', () => {
    const before = assignPlaces({}, holding({ a: 1, b: 1, c: 1 }))
    const without = assignPlaces(before, holding({ b: 1, c: 1 }))
    expect(without).toEqual({ 'topic:b': 1, 'topic:c': 2 })
    expect(assignPlaces(without, holding({ b: 1, c: 1, d: 1 }))).toEqual({
      'topic:b': 1,
      'topic:c': 2,
      'topic:d': 0,
    })
  })

  it('gives two topics that were kept with the same place one each', () => {
    const before = { 'topic:a': 2, 'topic:b': 2 }
    expect(assignPlaces(before, holding({ a: 1, b: 1 }))).toEqual({ 'topic:a': 2, 'topic:b': 0 })
  })
})

describe('regionOfTopic', () => {
  const places: Places = { 'topic:a': 0, others: 1 }

  it.each([
    ['a', 'topic:a'],
    ['b', 'others'],
    ['others', 'others'],
    ['', 'everywhere'],
  ])('puts the topic "%s" in %s', (topic, region) => {
    expect(regionOfTopic(places, topic)).toBe(region)
  })

  it('puts a topic without a place in everywhere while there are no others', () => {
    expect(regionOfTopic({ 'topic:a': 0 }, 'b')).toBe('everywhere')
  })
})

describe('the kept places', () => {
  it('reads what was written', () => {
    const kept = new Map<string, string>()
    writePlaces({ setItem: (key, value) => void kept.set(key, value) }, { 'topic:a': 4 })
    expect([...kept.keys()]).toEqual(['synapse-desktop.brain-places'])
    expect(readPlaces({ getItem: (key) => kept.get(key) ?? null })).toEqual({ 'topic:a': 4 })
  })

  it.each([null, 'not JSON', '[1]', '{"topic:a":7}', '{"topic:a":0.5}', '{"topic:a":"1"}'])(
    'has none when %s is kept',
    (value) => {
      expect(readPlaces({ getItem: () => value })).toEqual({})
    },
  )

  it('ignores a storage that fails', () => {
    const fail = () => {
      throw new Error('denied')
    }
    expect(readPlaces({ getItem: fail })).toEqual({})
    expect(() => writePlaces({ setItem: fail }, {})).not.toThrow()
  })
})
