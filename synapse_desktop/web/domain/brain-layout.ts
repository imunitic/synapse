// Where everything is on the map of the brain, in units of a map of 1000 by 720. The same entries
// always give the same map, and a new one moves only what is next to it.

import { forceCollide, forceSimulation, forceX, forceY, type SimulationNodeDatum } from 'd3-force'
import { addressOf, isStand, type BrainEntry } from './brain.ts'
import { regionOfTopic, type Places, type RegionKey } from './brain-regions.ts'

export const MAP = { width: 1000, height: 720 }

// A brain seen from the side, as SVG paths.
export const OUTLINE =
  'M77 340C75 160 290 62 505 62C760 62 923 190 923 345C923 440 860 500 800 528C770 538 745 530 742 550' +
  'C738 580 755 590 735 610C700 645 620 650 572 620C555 605 562 570 545 562C500 565 470 580 400 578' +
  'C310 575 255 560 232 535C215 510 220 485 190 480C160 475 130 475 115 455C92 425 78 385 77 340Z'
export const STEM = 'M549 566C565 620 580 655 600 694M660 642C660 665 665 680 672 694'

// cx, cy, rx, ry of a place at its full size.
type Place = readonly [number, number, number, number]
export const EVERYWHERE: Place = [520, 345, 90, 72]
export const PLACES: readonly Place[] = [
  [222, 315, 128, 112],
  [395, 168, 140, 70],
  [675, 190, 118, 80],
  [805, 372, 98, 88],
  [335, 498, 100, 58],
  [545, 490, 95, 56],
  [655, 590, 72, 36],
]
const EVERYWHERE_COLOUR = PLACES.length

export interface Region {
  key: RegionKey
  // The topic, 'everywhere' or 'others'.
  label: string
  // The place 0 to 6, and 7 for everywhere.
  colour: number
  cx: number
  cy: number
  rx: number
  ry: number
  count: number
}

export interface MapPoint {
  address: string
  entry: BrainEntry
  region: RegionKey
  x: number
  y: number
  r: number
}

// The addresses of two points.
export interface MapLink {
  a: string
  b: string
}

export interface BrainLayout {
  regions: Region[]
  points: MapPoint[]
  links: MapLink[]
}

const POINT_GAP = 1
const STAND_RADIUS = 7
// How much of a region its points may cover, with the gap around each.
const MAX_COVERED = 0.65
// Smaller than this a point cannot be seen, and the gaps alone could cover a region.
const MIN_RADIUS = 0.2
const TICKS = 80

function regionAt(key: RegionKey, places: Places, count: number): Region {
  const colour = places[key] ?? EVERYWHERE_COLOUR
  const [cx, cy, rx, ry] = PLACES[colour] ?? EVERYWHERE
  // It grows in steps, so that its points do not move with each new one.
  const size = Math.min(1, 0.45 + 0.08 * Math.ceil(Math.log2(count + 1)))
  const label = key.startsWith('topic:') ? key.slice('topic:'.length) : key
  return { key, label, colour, cx, cy, rx: rx * size, ry: ry * size, count }
}

// 0 to 1 from a text: FNV-1a, and a mix at the end because short ids differ only in their last signs.
function hashOf(text: string, seed: number): number {
  let hash = 0x811c9dc5 ^ seed
  for (let i = 0; i < text.length; i += 1) {
    hash = Math.imul(hash ^ text.charCodeAt(i), 0x01000193)
  }
  hash = Math.imul(hash ^ (hash >>> 16), 0x85ebca6b)
  hash = Math.imul(hash ^ (hash >>> 13), 0xc2b2ae35)
  return ((hash ^ (hash >>> 16)) >>> 0) / 2 ** 32
}

const ANGLE_SEED = 0
const DISTANCE_SEED = 0x9e3779b9

// The root spreads the points evenly over the ellipse.
function homeOf(address: string, { cx, cy, rx, ry }: Region): { x: number; y: number } {
  const angle = 2 * Math.PI * hashOf(address, ANGLE_SEED)
  const distance = 0.88 * Math.sqrt(hashOf(address, DISTANCE_SEED))
  return { x: cx + rx * distance * Math.cos(angle), y: cy + ry * distance * Math.sin(angle) }
}

function radiiOf(entries: readonly BrainEntry[], region: Region): number[] {
  let radii = entries.map((entry) => {
    const radius = 4 + Math.min(4, Math.log2(1 + entry.uses))
    return isStand(entry) ? Math.max(STAND_RADIUS, radius) : radius
  })
  const isCrowded = () =>
    radii.reduce((sum, r) => sum + (r + POINT_GAP) ** 2, 0) > MAX_COVERED * region.rx * region.ry
  while (isCrowded() && radii.some((r) => r > MIN_RADIUS)) radii = radii.map((r) => r * 0.85)
  return radii
}

interface Node extends SimulationNodeDatum {
  address: string
  entry: BrainEntry
  x: number
  y: number
  home: { x: number; y: number }
  r: number
}

function pointsOf(region: Region, entries: readonly BrainEntry[]): MapPoint[] {
  const held = entries
    .map((entry) => ({ entry, address: addressOf(entry) }))
    .sort((a, b) => (a.address < b.address ? -1 : 1))
  const radii = radiiOf(
    held.map(({ entry }) => entry),
    region,
  )
  const centre = held.findIndex(({ entry }) => isStand(entry))
  const nodes = held.map(({ address, entry }, i): Node => {
    const r = radii[i] ?? MIN_RADIUS
    if (i !== centre) {
      const home = homeOf(address, region)
      return { address, entry, ...home, home, r }
    }
    const { cx: x, cy: y } = region
    return { address, entry, x, y, fx: x, fy: y, home: { x, y }, r }
  })
  forceSimulation(nodes)
    .force('x', forceX<Node>(({ home }) => home.x).strength(0.2))
    .force('y', forceY<Node>(({ home }) => home.y).strength(0.2))
    .force('collide', forceCollide<Node>(({ r }) => r + POINT_GAP).iterations(2))
    .stop()
    .tick(TICKS)
  return nodes.map(({ address, entry, x, y, r }) => {
    const out = Math.hypot((x - region.cx) / region.rx, (y - region.cy) / region.ry)
    const pull = out > 1 ? 1 / out : 1
    return {
      address,
      entry,
      region: region.key,
      x: region.cx + (x - region.cx) * pull,
      y: region.cy + (y - region.cy) * pull,
      r,
    }
  })
}

// One for each pair of which both are held.
function linksOf(entries: readonly BrainEntry[]): MapLink[] {
  const addresses = new Map(entries.map((entry) => [entry.id, addressOf(entry)]))
  const links = new Map<string, MapLink>()
  for (const entry of entries) {
    for (const id of entry.links) {
      const other = addresses.get(id)
      if (other === undefined || id === entry.id) continue
      const own = addressOf(entry)
      const [a, b] = own < other ? [own, other] : [other, own]
      links.set(JSON.stringify([a, b]), { a, b })
    }
  }
  return [...links.values()].sort((one, two) =>
    one.a === two.a ? (one.b < two.b ? -1 : 1) : one.a < two.a ? -1 : 1,
  )
}

// The regions are in the order of their places, and everywhere is the last.
export function layoutOf(entries: readonly BrainEntry[], places: Places): BrainLayout {
  const byRegion = new Map<RegionKey, BrainEntry[]>([['everywhere', []]])
  for (const entry of entries) {
    const key = regionOfTopic(places, entry.topic)
    const held = byRegion.get(key)
    if (held === undefined) byRegion.set(key, [entry])
    else held.push(entry)
  }
  const regions = [...byRegion]
    .map(([key, held]) => regionAt(key, places, held.length))
    .sort((a, b) => a.colour - b.colour)
  return {
    regions,
    points: regions.flatMap((region) => pointsOf(region, byRegion.get(region.key) ?? [])),
    links: linksOf(entries),
  }
}

// Where something that is not held is shown, by its address.
export function placeOfGone(
  layout: BrainLayout,
  places: Places,
  topic: string,
  id: string,
): { x: number; y: number } {
  const key = regionOfTopic(places, topic)
  const region = layout.regions.find((held) => held.key === key) ?? regionAt(key, places, 0)
  return id.startsWith('stand:') ? { x: region.cx, y: region.cy } : homeOf(id, region)
}

export interface View {
  scale: number
  left: number
  top: number
}

// The whole map, in the middle of a space of this size.
export function viewOf(width: number, height: number): View {
  const scale = Math.min(width / MAP.width, height / MAP.height)
  return {
    scale,
    left: (width - MAP.width * scale) / 2,
    top: (height - MAP.height * scale) / 2,
  }
}
