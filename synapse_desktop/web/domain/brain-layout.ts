// Where everything is on the map of the brain, in units of a map of 1000 by 720. The map is a stack
// of layers: what is always there on top, then the lessons, the intentions, the experiences, the
// sessions they come from and the notes of the vault as the ground. A topic is a column through all of them. The same
// entries always give the same map.

import { forceCollide, forceSimulation, forceX, forceY, type SimulationNodeDatum } from 'd3-force'
import { regionOfTopic, type Places, type RegionKey } from './brain-regions.ts'
import { addressOf, isStand, sourceOf, type BrainEntry, type BrainSource } from './brain.ts'

export const MAP = { width: 1000, height: 720 }

// A plate is seen from the front and a little from above, so its far edge is moved to the right by
// as much as it is deep.
export const PLATE = { left: 158, width: 696, thickness: 6 }
const DEEPEST = 130
// Of a layer that holds nothing.
export const THIN = 14
// Room for two rows of names above the first plate.
export const NAMES = 50
const FIRST_TOP = NAMES + 4
const LAST_BOTTOM = MAP.height - 14
const GAP_BELOW = 34

// The layers of the brain map.
export type LayerKey = 'pinned' | 'lessons' | 'intentions' | 'experiences' | 'sessions' | 'vault'

const LAYERS: readonly { key: LayerKey; label: string; about: string; empty: string }[] = [
  { key: 'pinned', label: 'Always there', about: 'pinned', empty: 'Nothing is pinned.' },
  { key: 'lessons', label: 'Lessons', about: 'how to work', empty: 'No lesson yet.' },
  {
    key: 'intentions',
    label: 'Intentions',
    about: 'what is to come',
    empty: 'Nothing to be done.',
  },
  {
    key: 'experiences',
    label: 'Experiences',
    about: 'what happened',
    empty: 'No experience yet.',
  },
  {
    key: 'sessions',
    label: 'Sessions',
    about: 'where from',
    empty: 'Nothing here comes from a session.',
  },
  { key: 'vault', label: 'Vault', about: 'notes', empty: 'Nothing here comes from a note yet.' },
]

// One layer of the map, drawn as a plate.
export interface Layer {
  key: LayerKey
  label: string
  about: string
  // Said on the thin plate of a layer that holds nothing.
  empty: string
  count: number
  // The far edge of its plate, and how deep it is.
  top: number
  depth: number
}

// The column of a topic, from its left to its right side on the near edge of a plate.
export interface Region {
  key: RegionKey
  // The topic, 'everywhere' or 'others'.
  label: string
  // The place 0 to 6, and 7 for everywhere.
  colour: number
  from: number
  to: number
  count: number
}

// What lies on a plate and can be pointed at.
export interface Spot {
  address: string
  x: number
  y: number
  r: number
}

// An entry's place on the map.
export interface MapPoint extends Spot {
  entry: BrainEntry
  region: RegionKey
}

// A session or a note that entries come from.
export interface Root extends Spot {
  source: Exclude<BrainSource, { kind: 'none' }>
  label: string
  // The addresses of the entries.
  entries: string[]
}

// The addresses of two points.
export interface MapLink {
  a: string
  b: string
}

// Everything the map draws and where.
export interface BrainLayout {
  layers: Layer[]
  regions: Region[]
  points: MapPoint[]
  roots: Root[]
  // From the address of an entry to the one of its root.
  threads: ReadonlyMap<string, string>
  links: MapLink[]
}

// With more sessions or notes than this, only those with light say their name.
export const MAX_NAMED_ROOTS = 10
const ROOT_ROWS = 4
const STAND_RADIUS = 10
const MIN_RADIUS = 1.5
const POINT_GAP = 4
const EDGE = 10
// How much of a column its points cover at most, with their gaps.
const MAX_COVERED = 0.36
const TICKS = 80

// A place on a plate: across from its left side, and down from its far edge.
export function onPlate(
  { top, depth }: Pick<Layer, 'top' | 'depth'>,
  across: number,
  down: number,
): { x: number; y: number } {
  return { x: PLATE.left + across + depth - down, y: top + down }
}

// From 0 to 1 and the same for the same text: FNV-1a, with a mix at the end because short ids differ
// only in their last signs.
function hashOf(text: string, seed: number): number {
  let hash = 0x811c9dc5 ^ seed
  for (let i = 0; i < text.length; i += 1) {
    hash = Math.imul(hash ^ text.charCodeAt(i), 0x01000193)
  }
  hash = Math.imul(hash ^ (hash >>> 16), 0x85ebca6b)
  hash = Math.imul(hash ^ (hash >>> 13), 0xc2b2ae35)
  return ((hash ^ (hash >>> 16)) >>> 0) / 2 ** 32
}

const ACROSS_SEED = 0
const DOWN_SEED = 0x9e3779b9

type Column = Pick<Region, 'from' | 'to'>

// Where on a plate something wants to be.
function homeOf(address: string, { from, to }: Column, depth: number): { x: number; y: number } {
  const along = (low: number, high: number, share: number) =>
    low + EDGE + share * Math.max(0, high - low - 2 * EDGE)
  return {
    x: along(from, to, hashOf(address, ACROSS_SEED)),
    y: along(0, depth, hashOf(address, DOWN_SEED)),
  }
}

interface Wish {
  address: string
  r: number
  // Instead of the place that the address gives.
  x?: number
  y?: number
  // Stays in the middle.
  isCentre?: boolean
}

interface Node extends SimulationNodeDatum {
  address: string
  x: number
  y: number
  home: { x: number; y: number }
  r: number
}

function within(value: number, low: number, high: number): number {
  return low > high ? (low + high) / 2 : Math.min(high, Math.max(low, value))
}

// Puts each near the place it wants, pushed apart from the others and inside the column. They are pushed
// apart as the picture shows them, where the lean of the plate brings some closer together.
function spread(
  wishes: readonly Wish[],
  column: Column,
  depth: number,
): { address: string; x: number; y: number; r: number }[] {
  const lean = (y: number) => depth - y
  const held = wishes.toSorted((a, b) => (a.address < b.address ? -1 : 1))
  const width = column.to - column.from
  let scale = 1
  const covered = () =>
    held.reduce((sum, { r }) => sum + (scale * (2 * Math.max(r, MIN_RADIUS) + POINT_GAP)) ** 2, 0)
  while (covered() > MAX_COVERED * width * depth && scale > 0.1) scale *= 0.85
  const gap = scale * POINT_GAP
  const nodes = held.map(({ address, r, x, y, isCentre }): Node => {
    const home = homeOf(address, column, depth)
    if (x !== undefined) home.x = x
    if (y !== undefined) home.y = y
    home.x += lean(home.y)
    const node = { address, ...home, home, r: Math.max(MIN_RADIUS, scale * r) }
    if (isCentre !== true) return node
    const middle = { x: column.from + width / 2 + lean(depth / 2), y: depth / 2 }
    return { ...node, ...middle, home: middle, fx: middle.x, fy: middle.y }
  })
  const inside = ({ r }: Node, x: number, wanted: number) => {
    const y = within(wanted, r + gap, depth - r - gap)
    const [from, to] = [column.from + lean(y), column.to + lean(y)]
    return { x: within(x, from + r + gap, to - r - gap), y }
  }
  for (const node of nodes) Object.assign(node, inside(node, node.x, node.y))
  // The last force of a step, which lets no other one push anything over the edge.
  const stopAtEdge = () => {
    for (const node of nodes) {
      const next = inside(node, node.x + (node.vx ?? 0), node.y + (node.vy ?? 0))
      node.vx = next.x - node.x
      node.vy = next.y - node.y
    }
  }
  forceSimulation(nodes)
    .force('x', forceX<Node>(({ home }) => home.x).strength(0.1))
    .force('y', forceY<Node>(({ home }) => home.y).strength(0.1))
    .force('collide', forceCollide<Node>(({ r }) => r + gap / 2).iterations(4))
    .force('edge', stopAtEdge)
    .stop()
    .tick(TICKS)
  return nodes.map(({ address, x, y, r }) => ({ address, x: x - lean(y), y, r }))
}

const LAYER_OF: Readonly<Record<BrainEntry['type'], LayerKey>> = {
  fragment: 'lessons',
  intention: 'intentions',
  experience: 'experiences',
}

function layerOf(entry: BrainEntry): LayerKey {
  return entry.pinned ? 'pinned' : LAYER_OF[entry.type]
}

// What kind of entry an address is of, also of one that is not held.
export function typeOfAddress(address: string): BrainEntry['type'] {
  if (address.startsWith('f-')) return 'fragment'
  return address.startsWith('i-') ? 'intention' : 'experience'
}

// The plates one under another: the layers that hold something share the height.
function stack(counts: ReadonlyMap<LayerKey, number>): Layer[] {
  const isFull = (key: LayerKey) => (counts.get(key) ?? 0) > 0
  const full = LAYERS.filter(({ key }) => isFull(key)).length
  const between = (LAYERS.length - 1) * (GAP_BELOW + PLATE.thickness)
  const room = LAST_BOTTOM - FIRST_TOP - between - (LAYERS.length - full) * THIN
  const depth = Math.min(DEEPEST, room / Math.max(1, full))
  // What is left when no plate can be deeper goes above and below.
  let top = FIRST_TOP + (room - full * depth) / 2
  return LAYERS.map((layer): Layer => {
    const own = isFull(layer.key) ? depth : THIN
    const placed = { ...layer, count: counts.get(layer.key) ?? 0, top, depth: own }
    top += own + GAP_BELOW + PLATE.thickness
    return placed
  })
}

// How wide a column is beside the others. It grows in steps, so that one more entry seldom moves the
// others.
function weightOf(count: number): number {
  return 2 + 0.9 * 1.35 ** Math.ceil(Math.log2(1 + count))
}

// The columns are in the order of the places, and everywhere is the last.
function columnsOf(byRegion: ReadonlyMap<RegionKey, readonly BrainEntry[]>, places: Places) {
  const held = [...byRegion]
    .map(([key, entries]) => ({
      key,
      label: key.startsWith('topic:') ? key.slice('topic:'.length) : key,
      colour: places[key] ?? 7,
      count: entries.length,
    }))
    .sort((a, b) => a.colour - b.colour)
  const total = held.reduce((sum, { count }) => sum + weightOf(count), 0)
  let from = 0
  return held.map((region): Region => {
    const to = from + (PLATE.width * weightOf(region.count)) / total
    const column = { ...region, from, to }
    from = to
    return column
  })
}

const nameOfNote = (path: string) => (path.split('/').at(-1) ?? path).replace(/\.md$/, '')

function labelOf(source: Root['source']): string {
  if (source.kind === 'note') return nameOfNote(source.path)
  return source.day === '' ? source.harness : `${source.harness}, ${source.day}`
}

// The layout with the sessions called by their titles, by their ids.
export function withTitles(layout: BrainLayout, titles: ReadonlyMap<string, string>): BrainLayout {
  const roots = layout.roots.map((root) => {
    const title = root.source.kind === 'session' ? titles.get(root.source.id) : undefined
    return title === undefined ? root : { ...root, label: title }
  })
  return { ...layout, roots }
}

// Whether the address is that of a root, which stands for where entries come from.
export function isRootAddress(address: string): boolean {
  return address.startsWith('source:')
}

function rootsOf(entries: readonly BrainEntry[]): Omit<Root, keyof Omit<Spot, 'address'>>[] {
  const roots = new Map<string, Omit<Root, 'x' | 'y' | 'r'>>()
  for (const entry of entries) {
    const source = sourceOf(entry)
    if (source.kind === 'none') continue
    const address = `source:${entry.source}`
    const held = roots.get(address)
    const from = [...(held?.entries ?? []), addressOf(entry)]
    // The day of a session is the last one something was kept on.
    const isLater =
      held?.source.kind !== 'session' || source.kind !== 'session' || source.day > held.source.day
    const shown = held === undefined || isLater ? source : held.source
    roots.set(address, { address, source: shown, label: labelOf(shown), entries: from.sort() })
  }
  return [...roots.values()].sort((a, b) => (a.address < b.address ? -1 : 1))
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

// The addresses of what is linked with this one, whichever of the two holds the link.
export function partnersOf(links: readonly MapLink[], address: string): string[] {
  return links.flatMap(({ a, b }) => (a === address ? [b] : b === address ? [a] : []))
}

// Works out the map of these entries, with each topic in the place `places` gives it.
export function layoutOf(entries: readonly BrainEntry[], places: Places): BrainLayout {
  const byRegion = new Map<RegionKey, BrainEntry[]>()
  const counts = new Map<LayerKey, number>()
  const count = (key: LayerKey) => counts.set(key, (counts.get(key) ?? 0) + 1)
  for (const entry of entries) {
    const key = regionOfTopic(places, entry.topic)
    const held = byRegion.get(key)
    if (held === undefined) byRegion.set(key, [entry])
    else held.push(entry)
    count(layerOf(entry))
  }
  const found = rootsOf(entries)
  for (const { source } of found) count(source.kind === 'note' ? 'vault' : 'sessions')
  const layers = stack(counts)
  const regions = columnsOf(byRegion, places)

  // How far across the plates each entry is, and in which column.
  const across = new Map<string, { x: number; region: RegionKey }>()
  const points = regions.flatMap((region) =>
    layers.flatMap((layer): MapPoint[] => {
      const held = new Map(
        (byRegion.get(region.key) ?? [])
          .filter((entry) => layerOf(entry) === layer.key)
          .map((entry) => [addressOf(entry), entry]),
      )
      // Of several stands in one column the first by address is in the middle.
      const centre = [...held].flatMap(([key, entry]) => (isStand(entry) ? [key] : [])).sort()[0]
      const wishes = [...held].map(([address, entry]) => ({
        address,
        r: isStand(entry) ? STAND_RADIUS : 5 + Math.min(4, Math.log2(1 + entry.uses)),
        isCentre: address === centre,
      }))
      return spread(wishes, region, layer.depth).flatMap(({ address, x, y, r }) => {
        const entry = held.get(address)
        if (entry === undefined) return []
        across.set(address, { x, region: region.key })
        return [{ address, entry, region: region.key, ...onPlate(layer, x, y), r }]
      })
    }),
  )

  // A root is below the middle of what comes from it in the topic it has most of.
  const below = (from: readonly string[]): number => {
    const byColumn = new Map<RegionKey, number[]>()
    for (const address of from) {
      const spot = across.get(address)
      if (spot === undefined) continue
      byColumn.set(spot.region, [...(byColumn.get(spot.region) ?? []), spot.x])
    }
    const most = [...byColumn.values()].reduce<number[]>(
      (best, held) => (held.length > best.length ? held : best),
      [],
    )
    return most.reduce((sum, x) => sum + x, 0) / Math.max(1, most.length)
  }
  const roots = layers.flatMap((layer): Root[] => {
    if (layer.key !== 'sessions' && layer.key !== 'vault') return []
    const kind = layer.key === 'vault' ? 'note' : 'session'
    const held = new Map(
      found.filter(({ source }) => source.kind === kind).map((root) => [root.address, root]),
    )
    const wishes = [...held.values()].map(({ address, entries: from }): Wish => ({
      address,
      r: 6 + Math.min(7, 1.5 * Math.sqrt(from.length)),
      x: below(from),
    }))
    // While all say their names, those side by side are in different rows.
    if (wishes.length <= MAX_NAMED_ROOTS) {
      const rows = Math.min(ROOT_ROWS, wishes.length)
      const inOrder = wishes.toSorted((a, b) => (a.x ?? 0) - (b.x ?? 0))
      for (const [i, wish] of inOrder.entries()) {
        wish.y = (layer.depth * ((i % rows) + 0.5)) / rows
      }
    }
    return spread(wishes, { from: 0, to: PLATE.width }, layer.depth).flatMap(
      ({ address, x, y, r }) => {
        const root = held.get(address)
        return root === undefined ? [] : [{ ...root, ...onPlate(layer, x, y), r }]
      },
    )
  })

  return {
    layers,
    regions,
    points,
    roots,
    threads: new Map(roots.flatMap(({ address, entries: from }) => from.map((e) => [e, address]))),
    links: linksOf(entries),
  }
}

// The topic whose name is above the plates at this place, null when none is.
export function regionNamedAt({ layers, regions }: BrainLayout, x: number, y: number) {
  const [first] = layers
  if (first === undefined || y > first.top || y < first.top - NAMES) return null
  const across = x - PLATE.left - first.depth
  return regions.find(({ from, to }) => across >= from && across < to) ?? null
}

// Where something that is not held is shown, by its address: on its layer, in the column of its topic,
// or in the last column when the topic has none.
export function placeOfGone(
  { layers, regions }: BrainLayout,
  places: Places,
  topic: string,
  id: string,
): { x: number; y: number } {
  const key = regionOfTopic(places, topic)
  const column = regions.find((held) => held.key === key) ??
    regions.at(-1) ?? { from: 0, to: PLATE.width }
  const kind = LAYER_OF[typeOfAddress(id)]
  const layer = layers.find((held) => held.key === kind) ?? { top: 0, depth: THIN }
  if (id.startsWith('stand:')) {
    return onPlate(layer, (column.from + column.to) / 2, layer.depth / 2)
  }
  const { x, y } = homeOf(id, column, layer.depth)
  return onPlate(layer, x, y)
}

// How far the map is zoomed, and what it is moved by.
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
