// Draws the map of the brain on a canvas: what stands still once, and the light over it. The canvas
// counts in pixels of the page; `view` says where the map is in it.

import { isStand, lineOf, tabTitleOf, type BrainEntry } from '../domain/brain.ts'
import {
  MAP,
  MAX_NAMED_ROOTS,
  onPlate,
  partnersOf,
  PLATE,
  THIN,
  typeOfAddress,
  type BrainLayout,
  type Layer,
  type MapLink,
  type MapPoint,
  type Region,
  type Root,
  type View,
} from '../domain/brain-layout.ts'
import type { PointLight, Scene, Subject } from '../domain/brain-light.ts'
import { regionOfTopic, type Places } from '../domain/brain-regions.ts'

// The colours and type the map is drawn with.
export interface MapColours {
  // By the colour of a region.
  regions: string[]
  outline: string
  ground: string
  text: string
  // The sessions and notes.
  root: string
  flash: string
  wave: string
  // Around a point with light.
  ring: string
  // How strong a point without light is, from 0 to 1.
  unlit: number
  // It and those of the regions have six digits, because their glow ends in the same colour without
  // any of it.
  stopped: string
  mark: string
  // The size in pixels of the page.
  font: { family: string; size: number }
}

interface Place {
  x: number
  y: number
}

const FULL_TURN = 2 * Math.PI
const GONE_RADIUS = 5
const MAX_LABEL = 80
// How far a link rises over the plate at most.
const MAX_RISE = 34

// Reads them from the CSS in force on `element`, so that the map follows the theme.
export function coloursOf(element: Element): MapColours {
  const style = getComputedStyle(element)
  const colour = (name: string) => style.getPropertyValue(name).trim()
  return {
    regions: Array.from({ length: 8 }, (_, i) => colour(`--brain-${i}`)),
    outline: colour('--line'),
    ground: colour('--main'),
    text: colour('--text'),
    root: colour('--brain-root'),
    flash: colour('--brain-flash'),
    wave: colour('--glow'),
    ring: colour('--brain-ring'),
    unlit: parseFloat(colour('--brain-unlit')),
    stopped: colour('--glow-stopped'),
    mark: colour('--accent-text'),
    font: { family: style.fontFamily, size: parseFloat(style.fontSize) },
  }
}

// Draws in units of the map, and leaves the canvas as it was.
function onMap(ctx: CanvasRenderingContext2D, view: View, draw: () => void): void {
  ctx.save()
  ctx.translate(view.left, view.top)
  ctx.scale(view.scale, view.scale)
  draw()
  ctx.restore()
}

function circle(ctx: CanvasRenderingContext2D, { x, y }: Place, r: number): void {
  ctx.beginPath()
  ctx.arc(x, y, r, 0, FULL_TURN)
}

// Round for a fragment, a triangle for an intention and a diamond for an experience.
function shape(
  ctx: CanvasRenderingContext2D,
  spot: Place,
  r: number,
  type: BrainEntry['type'],
): void {
  if (type === 'fragment') {
    circle(ctx, spot, r)
    return
  }
  const { x, y } = spot
  ctx.beginPath()
  ctx.moveTo(x, y - r)
  if (type === 'intention') {
    ctx.lineTo(x + r, y + 0.8 * r)
    ctx.lineTo(x - r, y + 0.8 * r)
  } else {
    ctx.lineTo(x + r, y)
    ctx.lineTo(x, y + r)
    ctx.lineTo(x - r, y)
  }
  ctx.closePath()
}

// The part of a plate between two places across it.
function plate(
  ctx: CanvasRenderingContext2D,
  layer: Layer,
  { from, to }: Pick<Region, 'from' | 'to'>,
) {
  const corners = [
    onPlate(layer, from, 0),
    onPlate(layer, to, 0),
    onPlate(layer, to, layer.depth),
    onPlate(layer, from, layer.depth),
  ]
  ctx.beginPath()
  for (const { x, y } of corners) ctx.lineTo(x, y)
  ctx.closePath()
}

const WHOLE = { from: 0, to: PLATE.width }

function rootShape(ctx: CanvasRenderingContext2D, { x, y, r }: Pick<Root, 'x' | 'y' | 'r'>): void {
  ctx.beginPath()
  ctx.roundRect(x - r, y - 0.7 * r, 2 * r, 1.4 * r, 0.35 * r)
}

// From an entry down to where it comes from.
function thread(ctx: CanvasRenderingContext2D, from: Place, to: Place): void {
  const bend = (to.y - from.y) / 2
  ctx.beginPath()
  ctx.moveTo(from.x, from.y)
  ctx.bezierCurveTo(from.x, from.y + bend, to.x, to.y - bend, to.x, to.y)
  ctx.stroke()
}

// Between two linked entries. It rises over the plate, so that it is seen to pass over what lies
// between them.
function arc(ctx: CanvasRenderingContext2D, a: Place, b: Place): void {
  const rise = Math.min(MAX_RISE, 0.3 * Math.hypot(b.x - a.x, b.y - a.y))
  ctx.beginPath()
  ctx.moveTo(a.x, a.y)
  ctx.quadraticCurveTo((a.x + b.x) / 2, (a.y + b.y) / 2 - 2 * rise, b.x, b.y)
  ctx.stroke()
}

function colourOf({ colour }: Region, colours: MapColours): string {
  return colours.regions[colour] ?? colours.text
}

function byAddress<T extends { address: string }>(held: readonly T[]): Map<string, T> {
  return new Map(held.map((one) => [one.address, one]))
}

function coloursByRegion(layout: BrainLayout, colours: MapColours): Map<string, string> {
  return new Map(layout.regions.map((region) => [region.key, colourOf(region, colours)]))
}

// The text on one line, with "…" when it is wider than there is room.
function fitted(ctx: CanvasRenderingContext2D, text: string, room: number): string {
  // By code points, so that no character is cut in two.
  const signs = [...text.replace(/\s+/g, ' ')]
  if (signs.length <= MAX_LABEL && ctx.measureText(signs.join('')).width <= room) {
    return signs.join('')
  }
  let length = Math.min(signs.length, MAX_LABEL)
  const cut = () => `${signs.slice(0, length).join('').trimEnd()}…`
  while (length > 1 && ctx.measureText(cut()).width > room) length -= 1
  return cut()
}

function setFont(
  ctx: CanvasRenderingContext2D,
  { font: { family, size } }: MapColours,
  view: View,
  share = 1,
  weight = 400,
): number {
  const units = (share * size) / view.scale
  ctx.font = `${weight} ${units}px ${family}`
  return units
}

// The plate of a layer with the columns on it, and its name at the left.
function drawLayer(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  layer: Layer,
  colours: MapColours,
  view: View,
): void {
  const isEmpty = layer.count === 0
  const near = onPlate(layer, 0, layer.depth)
  // Its front side gives the plate a body.
  ctx.globalAlpha = isEmpty ? 0.35 : 0.7
  ctx.fillStyle = colours.outline
  ctx.fillRect(near.x, near.y, PLATE.width, PLATE.thickness)

  plate(ctx, layer, WHOLE)
  ctx.globalAlpha = 0.75
  ctx.fillStyle = colours.ground
  ctx.fill()
  for (const region of layout.regions) {
    plate(ctx, layer, region)
    ctx.globalAlpha = isEmpty ? 0.06 : 0.13
    ctx.fillStyle = colourOf(region, colours)
    ctx.fill()
    ctx.globalAlpha = isEmpty ? 0.15 : 0.35
    ctx.strokeStyle = colourOf(region, colours)
    ctx.lineWidth = 1
    ctx.stroke()
  }

  const room = PLATE.left - 14
  const middle = layer.top + layer.depth / 2
  ctx.textAlign = 'left'
  ctx.textBaseline = 'middle'
  ctx.fillStyle = colours.text
  const size = setFont(ctx, colours, view, 1, 600)
  ctx.globalAlpha = isEmpty ? 0.6 : 0.95
  ctx.fillText(fitted(ctx, layer.label, room), 4, isEmpty ? middle : middle - 0.65 * size)
  setFont(ctx, colours, view, 0.85)
  ctx.globalAlpha = 0.7
  if (isEmpty) {
    const left = PLATE.left + THIN + 10
    ctx.fillText(fitted(ctx, layer.empty, PLATE.width - 20), left, middle)
  } else ctx.fillText(fitted(ctx, layer.about, room), 4, middle + 0.65 * size)
}

// At its right, up to the next one that is as high.
function drawRootName(
  ctx: CanvasRenderingContext2D,
  root: Root,
  roots: readonly Root[],
  colours: MapColours,
  view: View,
): void {
  const size = setFont(ctx, colours, view, 0.85)
  ctx.textAlign = 'left'
  ctx.textBaseline = 'middle'
  const left = root.x + root.r + 5 / view.scale
  const end = roots.reduce(
    (nearest, { x, y, r }) =>
      x > root.x && Math.abs(y - root.y) < size ? Math.min(nearest, x - r) : nearest,
    MAP.width,
  )
  const room = Math.min(260, end - left - 6)
  if (room < 3 * size) return
  const text = fitted(ctx, root.label, room)
  ctx.lineJoin = 'round'
  ctx.lineWidth = 4 / view.scale
  ctx.strokeStyle = colours.ground
  ctx.globalAlpha = 0.7
  ctx.strokeText(text, left, root.y)
  ctx.globalAlpha = 0.9
  ctx.fillStyle = colours.text
  ctx.fillText(text, left, root.y)
}

// The threads with the plates over them, the links, and what lies on the plates without light.
export function drawStill(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  colours: MapColours,
  view: View,
): void {
  const points = byAddress(layout.points)
  const roots = byAddress(layout.roots)
  const regionColours = coloursByRegion(layout, colours)
  onMap(ctx, view, () => {
    ctx.lineCap = 'round'
    ctx.lineWidth = 1.2
    // Many threads together are not one bright area.
    ctx.globalAlpha = Math.max(0.08, Math.min(0.4, 24 / Math.max(1, layout.threads.size)))
    for (const [address, root] of layout.threads) {
      const [from, to] = [points.get(address), roots.get(root)]
      if (from === undefined || to === undefined) continue
      ctx.strokeStyle = regionColours.get(from.region) ?? colours.outline
      thread(ctx, from, to)
    }

    for (const layer of layout.layers.toReversed()) drawLayer(ctx, layout, layer, colours, view)

    // Only a hint that there are links; a marked entry shows its own.
    ctx.globalAlpha = 0.16
    ctx.lineWidth = 1
    for (const { a, b } of layout.links) {
      const [from, to] = [points.get(a), points.get(b)]
      if (from === undefined || to === undefined) continue
      ctx.strokeStyle = regionColours.get(from.region) ?? colours.outline
      arc(ctx, from, to)
    }

    for (const point of layout.points) {
      ctx.globalAlpha = colours.unlit
      shape(ctx, point, point.r, point.entry.type)
      ctx.fillStyle = regionColours.get(point.region) ?? colours.outline
      ctx.fill()
      ctx.globalAlpha = 1
      if (point.entry.pinned) drawPin(ctx, point, colours)
    }
    for (const root of layout.roots) {
      ctx.globalAlpha = 0.85
      rootShape(ctx, root)
      ctx.fillStyle = colours.root
      ctx.fill()
    }
    for (const kind of ['session', 'note'] as const) {
      const held = layout.roots.filter(({ source }) => source.kind === kind)
      if (held.length > MAX_NAMED_ROOTS) continue
      for (const root of held) drawRootName(ctx, root, held, colours, view)
    }

    const [first] = layout.layers
    if (first === undefined) return
    ctx.globalAlpha = 1
    const size = setFont(ctx, colours, view, 0.95, 600)
    ctx.textAlign = 'center'
    ctx.textBaseline = 'bottom'
    // When one does not fit, every other name goes a row up, where it has the room of two.
    const isTight = layout.regions.some(
      ({ from, to, label }) => ctx.measureText(label).width > to - from - 4,
    )
    for (const [i, region] of layout.regions.entries()) {
      const { from, to } = region
      ctx.fillStyle = colourOf(region, colours)
      const { x, y } = onPlate(first, (from + to) / 2, 0)
      const room = (isTight ? 1.9 : 1) * (to - from) - 4
      const up = isTight && i % 2 === 1 ? 1.35 * size : 0
      ctx.fillText(fitted(ctx, region.label, room), x, y - 5 - up)
    }
  })
}

function drawPin(ctx: CanvasRenderingContext2D, point: MapPoint, colours: MapColours): void {
  circle(ctx, point, point.r + 2.5)
  ctx.strokeStyle = colours.text
  ctx.lineWidth = 1.5
  ctx.stroke()
}

const gradients = new Map<string, CanvasGradient>()

// A round glow of radius 1 around 0, which is scaled where it is drawn.
function gradientOf(ctx: CanvasRenderingContext2D, colour: string): CanvasGradient {
  const made = gradients.get(colour)
  if (made !== undefined) return made
  const gradient = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
  gradient.addColorStop(0, colour)
  gradient.addColorStop(0.4, `${colour}80`)
  gradient.addColorStop(1, `${colour}00`)
  gradients.set(colour, gradient)
  return gradient
}

function drawGlow(
  ctx: CanvasRenderingContext2D,
  { x, y }: Place,
  radius: number,
  colour: string,
  strength: number,
): void {
  ctx.save()
  ctx.translate(x, y)
  ctx.scale(radius, radius)
  ctx.globalAlpha = strength
  ctx.fillStyle = gradientOf(ctx, colour)
  circle(ctx, { x: 0, y: 0 }, 1)
  ctx.fill()
  ctx.restore()
}

// A light that goes over the layers, `down` from 0 at the top one to 1 at the last.
function drawSweep(
  ctx: CanvasRenderingContext2D,
  layers: readonly Layer[],
  colour: string,
  down: number,
): void {
  for (const [i, layer] of layers.entries()) {
    const strength = 1 - Math.abs(down * (layers.length - 1) - i)
    if (strength <= 0) continue
    plate(ctx, layer, WHOLE)
    ctx.fillStyle = colour
    ctx.globalAlpha = 0.25 * strength
    ctx.fill()
    ctx.strokeStyle = colour
    ctx.globalAlpha = 0.8 * strength
    ctx.lineWidth = 2
    ctx.stroke()
  }
}

// The threads of what has light, down to where it comes from.
function drawLitThreads(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  points: ReadonlyMap<string, MapPoint>,
  roots: ReadonlyMap<string, Root>,
  scene: Scene,
  colours: MapColours,
  view: View,
): void {
  const regionColours = coloursByRegion(layout, colours)
  const strongest = new Map<Root, { glow: number; colour: string }>()
  for (const [address, { glow, flash, stopped }] of scene.points) {
    const from = points.get(address)
    const to = roots.get(layout.threads.get(address) ?? '')
    if (from === undefined || to === undefined) continue
    const colour = regionColours.get(from.region) ?? colours.outline
    ctx.strokeStyle = stopped ? colours.stopped : colour
    ctx.globalAlpha = 0.8 * glow
    ctx.lineWidth = 1.5 + 1.5 * flash
    thread(ctx, from, to)
    if (glow >= (strongest.get(to)?.glow ?? 0)) strongest.set(to, { glow, colour })
  }
  for (const [root, { glow, colour }] of strongest) {
    drawGlow(ctx, root, root.r + 14, colour, 0.7 * glow)
    rootShape(ctx, root)
    ctx.globalAlpha = 1
    ctx.fillStyle = colours.root
    ctx.fill()
    const alike = layout.roots.filter(({ source }) => source.kind === root.source.kind)
    if (alike.length > MAX_NAMED_ROOTS && glow > 0.3) {
      drawRootName(ctx, root, [...strongest.keys()], colours, view)
    }
  }
}

// Lets everything on the plates step back behind a marked entry.
function drawVeil(ctx: CanvasRenderingContext2D, layout: BrainLayout, colours: MapColours): void {
  const [first] = layout.layers
  if (first === undefined) return
  ctx.globalAlpha = 0.6
  ctx.fillStyle = colours.ground
  ctx.fillRect(PLATE.left, first.top, MAP.width - PLATE.left, MAP.height - first.top)
}

// The mark on an entry with its thread, or on a session or note with all that comes from it.
function drawMark(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  points: ReadonlyMap<string, MapPoint>,
  roots: ReadonlyMap<string, Root>,
  marked: string,
  colours: MapColours,
): void {
  const root = roots.get(marked) ?? roots.get(layout.threads.get(marked) ?? '')
  const from = roots.get(marked)?.entries ?? [marked]
  ctx.strokeStyle = colours.mark
  ctx.globalAlpha = 1
  for (const address of from) {
    const point = points.get(address)
    if (point === undefined) continue
    if (root !== undefined) {
      ctx.lineWidth = 1.5
      thread(ctx, point, root)
    }
    ctx.lineWidth = address === marked ? 3 : 1.5
    circle(ctx, point, point.r + (address === marked ? 6 : 3))
    ctx.stroke()
  }
  if (root === undefined) return
  ctx.lineWidth = root.address === marked ? 3 : 1.5
  rootShape(ctx, { ...root, r: root.r + 5 })
  ctx.stroke()
}

// The links of an entry with what they lead to. With `only`, that one stands out among them.
function drawLinksOf(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  points: ReadonlyMap<string, MapPoint>,
  address: string,
  only: string | null,
  colours: MapColours,
): void {
  const from = points.get(address)
  if (from === undefined) return
  const regionColours = coloursByRegion(layout, colours)
  const colour = (point: MapPoint) => regionColours.get(point.region) ?? colours.outline
  const partners = partnersOf(layout.links, address).flatMap((one) => points.get(one) ?? [])
  const strength = (point: MapPoint) => (only === null || point.address === only ? 1 : 0.25)
  for (const partner of partners) {
    ctx.strokeStyle = colour(from)
    ctx.globalAlpha = 0.9 * strength(partner)
    ctx.lineWidth = partner.address === only ? 3 : 1.75
    arc(ctx, from, partner)
  }
  for (const point of [...partners, from]) {
    ctx.globalAlpha = point === from ? 1 : strength(point)
    shape(ctx, point, point.r + 2.2, point.entry.type)
    ctx.fillStyle = colours.ring
    ctx.fill()
    shape(ctx, point, point.r, point.entry.type)
    ctx.fillStyle = colour(point)
    ctx.fill()
    if (point === from) continue
    circle(ctx, point, point.r + 4)
    ctx.strokeStyle = colour(point)
    ctx.lineWidth = 1.5
    ctx.stroke()
  }
}

// Its line, above it or below it when there is no room.
function drawHovered(
  ctx: CanvasRenderingContext2D,
  { x, y, r }: { x: number; y: number; r: number },
  said: string,
  colours: MapColours,
  view: View,
): void {
  const unit = 1 / view.scale
  const size = setFont(ctx, colours, view)
  ctx.textAlign = 'left'
  ctx.textBaseline = 'middle'
  const padding = 8 * unit
  const text = fitted(ctx, said, MAP.width - 2 * padding)
  const width = ctx.measureText(text).width + 2 * padding
  const height = size + 1.5 * padding
  const left = Math.min(Math.max(0, x - width / 2), MAP.width - width)
  const above = y - r - padding - height
  const top = above >= 0 ? above : y + r + padding
  ctx.globalAlpha = 1
  ctx.beginPath()
  ctx.roundRect(left, top, width, height, 4 * unit)
  ctx.fillStyle = colours.ground
  ctx.fill()
  ctx.strokeStyle = colours.outline
  ctx.lineWidth = unit
  ctx.stroke()
  ctx.fillStyle = colours.text
  ctx.fillText(text, left + padding, top + height / 2)
}

// The light over what stands still, the mark, and the line of the point under the pointer.
export function drawLight(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  scene: Scene,
  colours: MapColours,
  view: View,
  extra: {
    marked: string | null
    hovered: string | null
    // The link the card beside the map points at.
    pointed: MapLink | null
    // The topic whose name is under the pointer.
    named: Region | null
    placeOf: (subject: Subject) => Place
  },
): void {
  const points = byAddress(layout.points)
  const roots = byAddress(layout.roots)
  const regionColours = coloursByRegion(layout, colours)
  const places: Places = Object.fromEntries(layout.regions.map(({ key, colour }) => [key, colour]))
  const colourOfTopic = (topic: string) =>
    regionColours.get(regionOfTopic(places, topic)) ?? colours.outline
  const experiences = layout.layers.find(({ key }) => key === 'experiences')

  const drawLinks = () => {
    ctx.lineWidth = 1.5
    for (const { a, b } of layout.links) {
      const [from, to] = [points.get(a), points.get(b)]
      const [one, other] = [scene.points.get(a), scene.points.get(b)]
      // What is linked to a glowing point has light too, so a link with a dark end has none.
      if (!from || !to || !one || !other) continue
      ctx.strokeStyle = regionColours.get(from.region) ?? colours.outline
      ctx.globalAlpha = 0.6 * Math.max(one.glow, other.glow)
      arc(ctx, from, to)
    }
  }

  const drawLit = (spot: Place, r: number, { glow, flash, stopped }: PointLight, own: string) => {
    const colour = stopped ? colours.stopped : own
    drawGlow(ctx, spot, r + 6 + 14 * glow, colour, 0.8 * glow)
    if (flash === 0) return
    drawGlow(ctx, spot, r + 20 + 30 * (1 - flash), colour, flash)
  }

  // The point itself in its own colour: larger, stronger and with a ring around it.
  const drawRinged = (point: MapPoint, { glow, stopped }: PointLight, own: string) => {
    const r = point.r * (1 + 0.25 * glow)
    shape(ctx, point, r + 2.2, point.entry.type)
    ctx.globalAlpha = glow
    ctx.fillStyle = colours.ring
    ctx.fill()
    shape(ctx, point, r, point.entry.type)
    ctx.globalAlpha = Math.max(colours.unlit, glow)
    ctx.fillStyle = stopped ? colours.stopped : own
    ctx.fill()
  }

  onMap(ctx, view, () => {
    if (scene.sleep !== null) {
      ctx.globalAlpha = 0.4
      ctx.fillStyle = colours.ground
      ctx.fillRect(0, 0, MAP.width, MAP.height)
      const { sleep } = scene
      // Asleep, what happened rises to be a lesson.
      drawSweep(ctx, layout.layers, colours.regions[0] ?? colours.text, 1 - ((sleep * 2) % 1))
    }

    for (const [topic, strength] of scene.pulses) {
      const key = regionOfTopic(places, topic)
      const region = layout.regions.find((held) => held.key === key)
      if (region === undefined || experiences === undefined) continue
      plate(ctx, experiences, region)
      const colour = colourOf(region, colours)
      ctx.fillStyle = colour
      ctx.globalAlpha = 0.3 * strength
      ctx.fill()
      ctx.strokeStyle = colour
      ctx.lineWidth = 3
      ctx.globalAlpha = strength
      ctx.stroke()
    }

    if (scene.wave !== null) drawSweep(ctx, layout.layers, colours.wave, scene.wave)

    drawLitThreads(ctx, layout, points, roots, scene, colours, view)

    drawLinks()

    for (const [address, light] of scene.points) {
      const point = points.get(address)
      if (point === undefined) continue
      const own = regionColours.get(point.region) ?? colours.outline
      drawLit(point, point.r, light, own)
      drawRinged(point, light, own)
      ctx.globalAlpha = light.flash
      ctx.fillStyle = colours.flash
      ctx.fill()
      ctx.globalAlpha = 1
      if (point.entry.pinned) drawPin(ctx, point, colours)
    }

    for (const subject of scene.gone) {
      const spot = extra.placeOf(subject)
      const light = scene.points.get(subject.address)
      if (light !== undefined) drawLit(spot, GONE_RADIUS, light, colourOfTopic(subject.topic))
      shape(ctx, spot, GONE_RADIUS, typeOfAddress(subject.address))
      ctx.globalAlpha = 1
      ctx.strokeStyle = colours.text
      ctx.lineWidth = 1.5
      ctx.stroke()
    }

    for (const { subject, into, progress } of scene.going) {
      const from = extra.placeOf(subject)
      const to =
        into === null ? from : extra.placeOf({ address: into, topic: subject.topic, gone: false })
      const spot = {
        x: from.x + (to.x - from.x) * progress,
        y: from.y + (to.y - from.y) * progress,
      }
      shape(ctx, spot, GONE_RADIUS, typeOfAddress(subject.address))
      ctx.globalAlpha = 1 - progress
      ctx.fillStyle = colourOfTopic(subject.topic)
      ctx.fill()
      ctx.strokeStyle = colours.text
      ctx.lineWidth = 1.5
      ctx.stroke()
    }

    const { marked, hovered, pointed } = extra
    if (marked !== null && points.has(marked)) drawVeil(ctx, layout, colours)
    const partners = marked === null ? [] : partnersOf(layout.links, marked)
    // A partner of the marked entry shows the link between them, and not its own.
    const isPartner = hovered !== null && partners.includes(hovered)
    const only = pointed !== null && pointed.a === marked ? pointed.b : isPartner ? hovered : null
    if (marked !== null) {
      drawLinksOf(ctx, layout, points, marked, only, colours)
      const source = roots.get(layout.threads.get(marked) ?? '')
      if (source !== undefined) {
        ctx.globalAlpha = 1
        rootShape(ctx, source)
        ctx.fillStyle = colours.root
        ctx.fill()
        drawRootName(ctx, source, [source], colours, view)
      }
      drawMark(ctx, layout, points, roots, marked, colours)
    }
    if (pointed !== null && pointed.a !== marked) {
      drawLinksOf(ctx, layout, points, pointed.a, pointed.b, colours)
    }
    if (hovered !== null && hovered !== marked && !isPartner) {
      drawLinksOf(ctx, layout, points, hovered, null, colours)
    }
    const point = points.get(hovered ?? '')
    const root = roots.get(extra.hovered ?? '')
    const [first] = layout.layers
    if (point !== undefined) {
      const { entry } = point
      drawHovered(ctx, point, isStand(entry) ? tabTitleOf(entry) : lineOf(entry), colours, view)
    } else if (root !== undefined) drawHovered(ctx, root, root.label, colours, view)
    else if (extra.named !== null && first !== undefined) {
      const { from, to, label } = extra.named
      drawHovered(ctx, { ...onPlate(first, (from + to) / 2, 0), r: 0 }, label, colours, view)
    }
  })
}
