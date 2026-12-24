import { describe, expect, it } from 'vitest'
import type { BrainEntry } from './brain.ts'
import {
  EVERYWHERE,
  layoutOf,
  OUTLINE,
  placeOfGone,
  PLACES,
  viewOf,
  type BrainLayout,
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

type Spot = readonly [number, number]
type Curve = [number, number, number, number, number, number]

// The spots along the outline, whose curves are all absolute cubic ones.
function outlineSpots(): Spot[] {
  const [first = '', ...curves] = OUTLINE.replace('Z', '').split('C')
  let from = first.slice(1).split(' ').map(Number) as [number, number]
  return curves.flatMap((curve) => {
    const [x1, y1, x2, y2, x, y] = curve.split(' ').map(Number) as Curve
    const [x0, y0] = from
    from = [x, y]
    return Array.from({ length: 50 }, (_, i): Spot => {
      const t = i / 50
      const u = 1 - t
      const along = (a: number, b: number, c: number, d: number) =>
        u ** 3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t ** 3 * d
      return [along(x0, x1, x2, x), along(y0, y1, y2, y)]
    })
  })
}

function isInside([x, y]: Spot, spots: readonly Spot[]): boolean {
  let inside = false
  spots.forEach(([ax, ay], i) => {
    const [bx, by] = spots[(i + 1) % spots.length]!
    if (ay > y !== by > y && x < ax + ((y - ay) / (by - ay)) * (bx - ax)) inside = !inside
  })
  return inside
}

const edgeOf = ([cx, cy, rx, ry]: (typeof PLACES)[number]) =>
  Array.from({ length: 360 }, (_, i): Spot => {
    const angle = (i * Math.PI) / 180
    return [cx + rx * Math.cos(angle), cy + ry * Math.sin(angle)]
  })

function expectInRegions({ points, regions }: BrainLayout) {
  const outside = points.filter(({ x, y, region }) => {
    const held = regions.find(({ key }) => key === region)
    if (held === undefined) return true
    return Math.hypot((x - held.cx) / held.rx, (y - held.cy) / held.ry) > 1 + 1e-9
  })
  expect(outside).toEqual([])
}

describe('the places', () => {
  const all = [...PLACES, EVERYWHERE]

  it('are inside the outline at their full size', () => {
    const outline = outlineSpots()
    const outside = all.flatMap((place, i) =>
      edgeOf(place).some((spot) => !isInside(spot, outline)) ? [i] : [],
    )
    expect(outside).toEqual([])
  })

  it('do not touch each other', () => {
    const touching = all.flatMap((place, i) =>
      all.flatMap(([cx, cy, rx, ry], j) =>
        i !== j && edgeOf(place).some(([x, y]) => Math.hypot((x - cx) / rx, (y - cy) / ry) <= 1)
          ? [`${i} and ${j}`]
          : [],
      ),
    )
    expect(touching).toEqual([])
  })
})

describe('layoutOf', () => {
  it('has only everywhere for an empty brain', () => {
    const { regions, points, links } = layout([])
    expect(regions).toMatchObject([{ key: 'everywhere', label: 'everywhere', colour: 7, count: 0 }])
    expect({ points, links }).toEqual({ points: [], links: [] })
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

  it('lets a region grow in steps up to its full size', () => {
    const [, , fullWidth, fullHeight] = PLACES[0]!
    const sizeOf = (count: number) => {
      const { rx, ry } = layout(many(count)).regions[0]!
      return [rx / fullWidth, ry / fullHeight].map((share) => Number(share.toFixed(4)))
    }
    expect(sizeOf(1)).toEqual([0.53, 0.53])
    expect(sizeOf(4)).toEqual(sizeOf(7))
    expect(sizeOf(8)).toEqual([0.77, 0.77])
    expect(sizeOf(200)).toEqual([1, 1])
  })

  it('makes a point larger with its uses, and a stand at least 7', () => {
    const held = layout([
      entry('f-0'),
      entry('f-3', { uses: 3 }),
      entry('f-many', { uses: 1000 }),
      stand('e-1'),
    ])
    const radii = ['f-0', 'f-3', 'f-many', 'stand:orchard'].map((id) => pointAt(held, id).r)
    expect(radii).toEqual([4, 6, 8, 7])
  })

  it('is the same for the same entries in another order', () => {
    const entries = many(60, (i) => ({
      topic: ['orchard', 'shop', ''][i % 3],
      links: [`f-${((i + 7) % 60) + 1}`],
    }))
    expect(layout(entries.toReversed())).toEqual(layout(entries))
  })

  it('moves only what is near when one comes to a region of 40', () => {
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

  it('keeps a stand with a new id in the centre of its region', () => {
    const [cx, cy] = PLACES[0]!
    for (const id of ['e-1', 'e-2']) {
      expect(pointAt(layout([...many(20), stand(id)]), 'stand:orchard')).toMatchObject({
        x: cx,
        y: cy,
      })
    }
  })

  it('puts the first by address of several stands in the centre', () => {
    const entries = [stand('e-1', 'b'), stand('e-2', 'a')]
    const held = layoutOf(entries, { others: 0 })
    const [cx, cy] = PLACES[0]!
    expect(pointAt(held, 'stand:a')).toMatchObject({ x: cx, y: cy })
    expect(pointAt(held, 'stand:b')).not.toMatchObject({ x: cx, y: cy })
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

  it('keeps 1,100 entries in their regions', () => {
    const topics = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', '']
    const held = layout(many(1100, (i) => ({ topic: topics[i % topics.length], uses: i % 20 })))
    expect(held.points).toHaveLength(1100)
    expectInRegions(held)
  })

  it('finds an end for more points than the smallest place can hold', () => {
    const held = layoutOf(many(2000), { 'topic:orchard': 6 })
    expect(held.points).toHaveLength(2000)
    expectInRegions(held)
  })
})

describe('placeOfGone', () => {
  const entries = many(5)
  const places = assignPlaces({}, entries)
  const held = layoutOf(entries, places)
  const [cx, cy] = PLACES[0]!

  it('is in the region of the topic and always the same', () => {
    const { x, y } = placeOfGone(held, places, 'orchard', 'f-gone')
    const { rx, ry } = held.regions[0]!
    expect(Math.hypot((x - cx) / rx, (y - cy) / ry)).toBeLessThan(1)
    expect(placeOfGone(held, places, 'orchard', 'f-gone')).toEqual({ x, y })
  })

  it('is the centre for a stand', () => {
    expect(placeOfGone(held, places, 'orchard', 'stand:orchard')).toEqual({ x: cx, y: cy })
  })

  it('is in everywhere for a topic that has no region', () => {
    const { x, y } = placeOfGone(held, places, 'gone', 'f-gone')
    const [ex, ey, rx, ry] = EVERYWHERE
    expect(Math.hypot((x - ex) / rx, (y - ey) / ry)).toBeLessThan(1)
  })
})

describe('viewOf', () => {
  it('shows the whole map in the middle', () => {
    expect(viewOf(2000, 720)).toEqual({ scale: 1, left: 500, top: 0 })
    expect(viewOf(500, 720)).toEqual({ scale: 0.5, left: 0, top: 180 })
  })
})
