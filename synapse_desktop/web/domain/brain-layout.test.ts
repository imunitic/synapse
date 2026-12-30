import { describe, expect, it } from 'vitest'
import type { BrainEntry } from './brain.ts'
import {
  layoutOf,
  MAP,
  onPlate,
  partnersOf,
  placeOfGone,
  PLATE,
  regionNamedAt,
  THIN,
  viewOf,
  withTitles,
  type BrainLayout,
  type Layer,
  type MapPoint,
  typeOfAddress,
} from './brain-layout.ts'
import { assignPlaces } from './brain-regions.ts'
import { fakeEntry } from './fake-brain.ts'

const entry = (id: string, more: Partial<BrainEntry> = {}) =>
  fakeEntry(id, { made: '2026-01-31T10:00:00Z', ...more })

const stand = (id: string, topic = 'orchard') =>
  entry(id, { type: 'experience', kind: 'stand', topic })

const many = (count: number, more: (i: number) => Partial<BrainEntry> = () => ({})) =>
  Array.from({ length: count }, (_, i) => entry(`f-${i + 1}`, more(i)))

const layout = (entries: readonly BrainEntry[]) => layoutOf(entries, assignPlaces({}, entries))

const pointAt = ({ points }: BrainLayout, address: string) => {
  const point = points.find((held) => held.address === address)
  if (point === undefined) throw new Error(`no point ${address}`)
  return point
}

const layerAt = ({ layers }: BrainLayout, key: string) => {
  const layer = layers.find((held) => held.key === key)
  if (layer === undefined) throw new Error(`no layer ${key}`)
  return layer
}

// How far across its plate a point is, from the left side.
const acrossOf = ({ top, depth }: Layer, { x, y }: { x: number; y: number }) =>
  x - PLATE.left - (depth - (y - top))

function layerOf({ entry: { pinned, type } }: MapPoint) {
  return pinned ? 'pinned' : type === 'fragment' ? 'lessons' : 'experiences'
}

function expectInColumns(held: BrainLayout) {
  const outside = held.points.filter((point) => {
    const layer = layerAt(held, layerOf(point))
    const column = held.regions.find(({ key }) => key === point.region)
    if (column === undefined) return true
    const across = acrossOf(layer, point)
    return (
      across < column.from ||
      across > column.to ||
      point.y < layer.top ||
      point.y > layer.top + layer.depth
    )
  })
  expect(outside).toEqual([])
}

describe('layoutOf', () => {
  it('has thin plates and nothing on them for an empty brain', () => {
    const { layers, regions, points, roots, links } = layout([])
    expect(layers.map(({ depth, count }) => [depth, count])).toEqual(Array(6).fill([THIN, 0]))
    expect({ regions, points, roots, links }).toEqual({
      regions: [],
      points: [],
      roots: [],
      links: [],
    })
  })

  it('puts the layers one under another inside the map, those that hold nothing thin', () => {
    const held = layout([
      entry('f-1', { source: 'episode claude:s1' }),
      entry('f-2', { source: 'research/Plums.md' }),
      entry('f-3', { pinned: true }),
      entry('i-1', { type: 'intention' }),
      stand('e-1'),
    ])
    for (const one of [held, layout([entry('f-1')]), layout([])]) {
      let bottom = 0
      for (const { top, depth, count } of one.layers) {
        expect(top).toBeGreaterThan(bottom)
        if (count === 0) expect(depth).toBe(THIN)
        else expect(depth).toBeGreaterThan(50)
        bottom = top + depth + PLATE.thickness
        expect(onPlate({ top, depth }, PLATE.width, 0).x).toBeLessThanOrEqual(MAP.width)
      }
      expect(bottom).toBeLessThanOrEqual(MAP.height)
    }
    expect(held.layers.map(({ key, count }) => [key, count])).toEqual([
      ['pinned', 1],
      ['lessons', 2],
      ['intentions', 1],
      ['experiences', 1],
      ['sessions', 1],
      ['vault', 1],
    ])
  })

  it('names and counts the regions in the order of their places', () => {
    const topics = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']
    const entries = topics.flatMap((topic, i) => [
      entry(`f-${topic}`, { topic }),
      ...(i < 6 ? [entry(`g-${topic}`, { topic })] : []),
    ])
    const { regions } = layout([...entries, entry('f-none', { topic: '' })])
    expect(regions.map(({ label, colour, count }) => [label, colour, count])).toEqual([
      ...topics.slice(0, 6).map((topic, i) => [topic, i, 2]),
      ['others', 6, 2],
      ['everywhere', 7, 1],
    ])
  })

  it('fills the width of the plates, wider for a topic that holds more', () => {
    const { regions } = layout([
      ...many(40),
      entry('f-a', { topic: 'a', made: '2026-02-01T10:00:00Z' }),
      entry('f-b', { topic: '' }),
    ])
    expect(regions.map(({ label }) => label)).toEqual(['orchard', 'a', 'everywhere'])
    expect(regions[0]!.from).toBe(0)
    expect(regions[1]!.from).toBe(regions[0]!.to)
    expect(regions[2]!.to).toBeCloseTo(PLATE.width)
    const widths = regions.map(({ from, to }) => to - from)
    expect(widths[0]).toBeGreaterThan(2 * widths[1]!)
    expect(widths[1]).toBeCloseTo(widths[2]!)
  })

  it('makes a point larger with its uses, and a stand the largest', () => {
    const held = layout([
      entry('f-0'),
      entry('f-3', { uses: 3 }),
      entry('f-many', { uses: 1000 }),
      stand('e-1'),
    ])
    const radii = ['f-0', 'f-3', 'f-many', 'stand:orchard'].map((id) => pointAt(held, id).r)
    expect(radii).toEqual([5, 7, 9, 10])
  })

  it('is the same for the same entries in another order', () => {
    const entries = many(60, (i) => ({
      topic: ['orchard', 'shop', ''][i % 3],
      links: [`f-${((i + 7) % 60) + 1}`],
    }))
    expect(layout(entries.toReversed())).toEqual(layout(entries))
  })

  it('moves only what is near when one comes to a column of 40', () => {
    const before = layout(many(40))
    const after = layout([...many(40), entry('f-new')])
    const added = pointAt(after, 'f-new')
    const far = before.points.filter(({ x, y }) => Math.hypot(x - added.x, y - added.y) > 40)
    expect(far.length).toBeGreaterThan(20)
    const moved = far.filter(({ address, x, y }) => {
      const now = pointAt(after, address)
      return Math.hypot(now.x - x, now.y - y) > 1
    })
    expect(moved).toEqual([])
  })

  it('lets no two of 100 points overlap', () => {
    const { points } = layout([stand('e-1'), ...many(99, (i) => ({ uses: i % 9 }))])
    const overlapping = points.flatMap((a, i) =>
      points
        .slice(i + 1)
        .filter((b) => Math.hypot(a.x - b.x, a.y - b.y) < a.r + b.r)
        .map((b) => `${a.address} and ${b.address}`),
    )
    expect(overlapping).toEqual([])
  })

  const middleOf = (held: BrainLayout, region: number) => {
    const { from, to } = held.regions[region]!
    const layer = layerAt(held, 'experiences')
    return onPlate(layer, (from + to) / 2, layer.depth / 2)
  }

  it('keeps a stand with a new id in the middle of its column', () => {
    for (const id of ['e-1', 'e-2']) {
      const held = layout([...many(20), stand(id)])
      const { x, y } = pointAt(held, 'stand:orchard')
      expect(x).toBeCloseTo(middleOf(held, 0).x)
      expect(y).toBeCloseTo(middleOf(held, 0).y)
    }
  })

  it('puts the first by address of several stands in the middle', () => {
    const held = layoutOf([stand('e-1', 'b'), stand('e-2', 'a')], { others: 0 })
    expect(pointAt(held, 'stand:a').x).toBeCloseTo(middleOf(held, 0).x)
    expect(pointAt(held, 'stand:b').x).not.toBeCloseTo(middleOf(held, 0).x)
  })

  it('has each session and note once, with threads from what comes from it', () => {
    const session = 'episode claude:s1'
    const held = layout([
      entry('f-2', { source: session }),
      entry('f-1', { source: session, made: '2026-02-03T10:00:00Z' }),
      entry('f-3', { source: 'research/Plums and pears.md' }),
      entry('f-4'),
    ])
    expect(held.roots.map(({ label, entries }) => [label, entries])).toEqual([
      ['claude, 2026-02-03', ['f-1', 'f-2']],
      ['Plums and pears', ['f-3']],
    ])
    expect([...held.threads]).toEqual([
      ['f-1', `source:${session}`],
      ['f-2', `source:${session}`],
      ['f-3', 'source:research/Plums and pears.md'],
    ])
    for (const [i, key] of ['sessions', 'vault'].entries()) {
      const { top, depth } = layerAt(held, key)
      expect(held.roots[i]!.y).toBeGreaterThan(top)
      expect(held.roots[i]!.y).toBeLessThan(top + depth)
    }
  })

  it('puts a session below the topic it has most of', () => {
    const source = 'episode claude:s1'
    const held = layout([
      ...many(3, () => ({ source })),
      entry('f-a', { source, topic: 'a', made: '2026-02-01T10:00:00Z' }),
    ])
    const { from, to } = held.regions[0]!
    const across = acrossOf(layerAt(held, 'sessions'), held.roots[0]!)
    expect(across).toBeGreaterThan(from)
    expect(across).toBeLessThan(to)
  })

  it('puts sessions side by side in different rows while all say their names', () => {
    const { roots } = layout(many(4, (i) => ({ source: `episode claude:s${i}` })))
    const rows = roots.map(({ y }) => y).sort((a, b) => a - b)
    expect(rows).toHaveLength(4)
    for (const i of [1, 2, 3]) expect(rows[i]! - rows[i - 1]!).toBeGreaterThan(15)
  })

  it('gives a link once, and only between two that are held', () => {
    const { links } = layout([
      entry('f-2', { links: ['f-1', 'f-gone', 'f-2'] }),
      entry('f-1', { links: ['f-2', 'e-1'] }),
      stand('e-1'),
    ])
    expect(links).toEqual([
      { a: 'f-1', b: 'f-2' },
      { a: 'f-1', b: 'stand:orchard' },
    ])
  })

  it('finds what is linked with an entry, whichever of the two holds the link', () => {
    const { links } = layout([
      entry('f-1', { links: ['f-2'] }),
      entry('f-2'),
      entry('f-3', { links: ['f-1'] }),
      entry('f-4', { links: ['f-2'] }),
    ])
    expect(partnersOf(links, 'f-1')).toEqual(['f-2', 'f-3'])
    expect(partnersOf(links, 'f-4')).toEqual(['f-2'])
    expect(partnersOf(links, 'f-9')).toEqual([])
  })

  it('keeps 1,100 entries from 200 sessions in their columns, and is quick', () => {
    const topics = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', '']
    const entries = many(1100, (i) => ({
      topic: topics[i % topics.length],
      uses: i % 20,
      type: i % 11 === 0 ? 'experience' : 'fragment',
      source: `episode claude:s${i % 200}`,
    }))
    const started = performance.now()
    const held = layout(entries)
    expect(performance.now() - started).toBeLessThan(2000)
    expect(held.points).toHaveLength(1100)
    expect(held.roots).toHaveLength(200)
    expectInColumns(held)
  })

  it('finds an end for more points than a column can hold', () => {
    const held = layoutOf(many(2000), { 'topic:orchard': 6 })
    expect(held.points).toHaveLength(2000)
    expectInColumns(held)
  })
})

describe('withTitles', () => {
  const held = layout([
    entry('f-1', { source: 'episode claude:s1' }),
    entry('f-2', { source: 'episode codex:s2', made: '2026-02-03T10:00:00Z' }),
    entry('f-3', { source: 's1' }),
  ])

  it('calls a session by its title, and leaves the others and the notes', () => {
    const titled = withTitles(held, new Map([['s1', 'Pruning the plums']]))
    expect(titled.roots.map(({ label }) => label)).toEqual([
      'Pruning the plums',
      'codex, 2026-02-03',
      's1',
    ])
    expect(titled.points).toBe(held.points)
  })
})

describe('regionNamedAt', () => {
  const held = layout([entry('f-1'), entry('f-2', { topic: '' })])
  const [first] = held.layers
  const { x } = onPlate(first!, held.regions[1]!.from + 5, 0)

  it('is the topic whose name is there', () => {
    expect(regionNamedAt(held, x, first!.top - 10)?.label).toBe('everywhere')
  })

  it('is none on the plates or beside the names', () => {
    expect(regionNamedAt(held, x, first!.top + 5)).toBeNull()
    expect(regionNamedAt(held, 5, first!.top - 10)).toBeNull()
  })
})

describe('placeOfGone', () => {
  const entries = [...many(5), stand('e-1'), entry('f-none', { topic: '' })]
  const places = assignPlaces({}, entries)
  const held = layoutOf(entries, places)

  const expectIn = (spot: { x: number; y: number }, key: string, region: number) => {
    const layer = layerAt(held, key)
    const { from, to } = held.regions[region]!
    expect(spot.y).toBeGreaterThan(layer.top)
    expect(spot.y).toBeLessThan(layer.top + layer.depth)
    expect(acrossOf(layer, spot)).toBeGreaterThan(from)
    expect(acrossOf(layer, spot)).toBeLessThan(to)
  }

  it('is on its layer in the column of its topic, and always the same', () => {
    const spot = placeOfGone(held, places, 'orchard', 'f-gone')
    expectIn(spot, 'lessons', 0)
    expect(placeOfGone(held, places, 'orchard', 'f-gone')).toEqual(spot)
    expectIn(placeOfGone(held, places, 'orchard', 'e-gone'), 'experiences', 0)
  })

  it('is the place of the stand for a stand', () => {
    const { x, y } = pointAt(held, 'stand:orchard')
    const spot = placeOfGone(held, places, 'orchard', 'stand:orchard')
    expect(spot.x).toBeCloseTo(x)
    expect(spot.y).toBeCloseTo(y)
  })

  it('is in the last column for a topic that has none', () => {
    expectIn(placeOfGone(held, places, 'gone', 'f-gone'), 'lessons', 1)
  })
})

describe('intentions', () => {
  const entries = [entry('i-1', { type: 'intention' }), stand('e-1'), entry('f-1')]
  const places = assignPlaces({}, entries)
  const held = layoutOf(entries, places)

  const isOn = ({ y }: { y: number }, key: string) => {
    const { top, depth } = layerAt(held, key)
    return y > top && y < top + depth
  }

  it('have a layer with its words between the lessons and the experiences', () => {
    expect(held.layers.map(({ key }) => key).slice(1, 4)).toEqual([
      'lessons',
      'intentions',
      'experiences',
    ])
    expect(layerAt(held, 'intentions')).toMatchObject({
      label: 'Intentions',
      empty: 'Nothing to be done.',
    })
    expect(isOn(pointAt(held, 'i-1'), 'intentions')).toBe(true)
  })

  it('are placed on their layer by the id when they are not held', () => {
    expect(isOn(placeOfGone(held, places, 'orchard', 'i-gone'), 'intentions')).toBe(true)
    expect(typeOfAddress('i-gone')).toBe('intention')
    expect(typeOfAddress('f-gone')).toBe('fragment')
    expect(typeOfAddress('e-gone')).toBe('experience')
    expect(typeOfAddress('stand:orchard')).toBe('experience')
  })
})

describe('viewOf', () => {
  it('shows the whole map in the middle', () => {
    expect(viewOf(2000, 720)).toEqual({ scale: 1, left: 500, top: 0 })
    expect(viewOf(500, 720)).toEqual({ scale: 0.5, left: 0, top: 180 })
  })
})
