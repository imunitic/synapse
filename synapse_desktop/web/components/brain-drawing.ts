// Draws the map of the brain on a canvas: what stands still once, and the light over it. The canvas
// counts in pixels of the page; `view` says where the map is in it.

import { isStand, lineOf, tabTitleOf } from '../domain/brain.ts'
import {
  EVERYWHERE,
  MAP,
  OUTLINE,
  STEM,
  type BrainLayout,
  type MapPoint,
  type Region,
  type View,
} from '../domain/brain-layout.ts'
import type { PointLight, Scene, Subject } from '../domain/brain-light.ts'
import { regionOfTopic, type Places } from '../domain/brain-regions.ts'

export interface MapColours {
  // By the colour of a region.
  regions: string[]
  outline: string
  ground: string
  text: string
  // The next three have six digits, because their glow ends in the same colour without any of it.
  glow: string
  flash: string
  stopped: string
  mark: string
  // The size in pixels of the page.
  font: { family: string; size: number }
}

interface Spot {
  x: number
  y: number
}

const FULL_TURN = 2 * Math.PI
const GONE_RADIUS = 5
const RINGS = 3
// From the middle of the map to its farthest corner of the outline.
const FARTHEST = 470
const MAX_LABEL = 80
// In pixels of the page, for the label of a small region.
const MIN_LABEL_ROOM = 120
const LABEL_GAP = 3

export function coloursOf(element: Element): MapColours {
  const style = getComputedStyle(element)
  const colour = (name: string) => style.getPropertyValue(name).trim()
  return {
    regions: Array.from({ length: 8 }, (_, i) => colour(`--brain-${i}`)),
    outline: colour('--line'),
    ground: colour('--main'),
    text: colour('--text'),
    glow: colour('--brain-light'),
    flash: colour('--brain-flash'),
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

function circle(ctx: CanvasRenderingContext2D, { x, y }: Spot, r: number): void {
  ctx.beginPath()
  ctx.arc(x, y, r, 0, FULL_TURN)
}

function shape(ctx: CanvasRenderingContext2D, spot: Spot, r: number, isExperience: boolean): void {
  if (!isExperience) {
    circle(ctx, spot, r)
    return
  }
  const { x, y } = spot
  ctx.beginPath()
  ctx.moveTo(x, y - r)
  ctx.lineTo(x + r, y)
  ctx.lineTo(x, y + r)
  ctx.lineTo(x - r, y)
  ctx.closePath()
}

function ellipse(ctx: CanvasRenderingContext2D, { cx, cy, rx, ry }: Region): void {
  ctx.beginPath()
  ctx.ellipse(cx, cy, rx, ry, 0, 0, FULL_TURN)
}

function line(ctx: CanvasRenderingContext2D, a: Spot, b: Spot): void {
  ctx.beginPath()
  ctx.moveTo(a.x, a.y)
  ctx.lineTo(b.x, b.y)
  ctx.stroke()
}

function colourOf({ colour }: Region, colours: MapColours): string {
  return colours.regions[colour] ?? colours.text
}

function pointsByAddress(layout: BrainLayout): Map<string, MapPoint> {
  return new Map(layout.points.map((point) => [point.address, point]))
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

// Above its region, where no point of it can be.
function drawLabel(
  ctx: CanvasRenderingContext2D,
  region: Region,
  colours: MapColours,
  view: View,
): void {
  const { family, size } = colours.font
  ctx.font = `600 ${size / view.scale}px ${family}`
  ctx.textAlign = 'center'
  ctx.textBaseline = 'bottom'
  ctx.lineJoin = 'round'
  ctx.lineWidth = 5 / view.scale
  ctx.strokeStyle = colours.ground
  ctx.fillStyle = colourOf(region, colours)
  const text = fitted(ctx, region.label, Math.max(2 * region.rx, MIN_LABEL_ROOM / view.scale))
  const bottom = region.cy - region.ry - LABEL_GAP / view.scale
  ctx.strokeText(text, region.cx, bottom)
  ctx.fillText(text, region.cx, bottom)
}

// The outline, the regions with their labels, the links, and the points without light.
export function drawStill(
  ctx: CanvasRenderingContext2D,
  layout: BrainLayout,
  colours: MapColours,
  view: View,
): void {
  const points = pointsByAddress(layout)
  const regionColours = coloursByRegion(layout, colours)
  onMap(ctx, view, () => {
    ctx.strokeStyle = colours.outline
    ctx.lineWidth = 2
    ctx.lineCap = 'round'
    ctx.stroke(new Path2D(OUTLINE))
    ctx.stroke(new Path2D(STEM))

    for (const region of layout.regions) {
      const colour = colourOf(region, colours)
      ellipse(ctx, region)
      ctx.fillStyle = colour
      ctx.globalAlpha = 0.14
      ctx.fill()
      ctx.strokeStyle = colour
      ctx.globalAlpha = 0.7
      ctx.lineWidth = 1.2
      ctx.setLineDash([6, 5])
      ctx.stroke()
      ctx.setLineDash([])
    }

    ctx.globalAlpha = 0.45
    ctx.lineWidth = 1
    for (const { a, b } of layout.links) {
      const [from, to] = [points.get(a), points.get(b)]
      if (from === undefined || to === undefined) continue
      ctx.strokeStyle = regionColours.get(from.region) ?? colours.outline
      line(ctx, from, to)
    }

    ctx.globalAlpha = 1
    for (const point of layout.points) {
      shape(ctx, point, point.r, point.entry.type === 'experience')
      ctx.fillStyle = regionColours.get(point.region) ?? colours.outline
      ctx.fill()
      if (point.entry.pinned) drawPin(ctx, point, colours)
    }

    for (const region of layout.regions) drawLabel(ctx, region, colours, view)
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
  { x, y }: Spot,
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

// Rings around the middle of the brain, each as far out as its number from 0 to 1 says, and weaker
// the farther out it is.
function drawRings(
  ctx: CanvasRenderingContext2D,
  colour: string,
  width: number,
  strength: number,
  rings: readonly number[],
): void {
  const [x, y] = EVERYWHERE
  ctx.save()
  ctx.clip(new Path2D(OUTLINE))
  ctx.strokeStyle = colour
  ctx.lineWidth = width
  for (const out of rings) {
    ctx.globalAlpha = strength * (1 - out)
    circle(ctx, { x, y }, FARTHEST * out)
    ctx.stroke()
  }
  ctx.restore()
}

function drawHovered(
  ctx: CanvasRenderingContext2D,
  point: MapPoint,
  colours: MapColours,
  view: View,
): void {
  const { family, size } = colours.font
  const unit = 1 / view.scale
  ctx.font = `${size * unit}px ${family}`
  ctx.textAlign = 'left'
  ctx.textBaseline = 'middle'
  const padding = 8 * unit
  const said = isStand(point.entry) ? tabTitleOf(point.entry) : lineOf(point.entry)
  const text = fitted(ctx, said, MAP.width - 2 * padding)
  const width = ctx.measureText(text).width + 2 * padding
  const height = size * unit + 1.5 * padding
  const left = Math.min(Math.max(0, point.x - width / 2), MAP.width - width)
  const above = point.y - point.r - padding - height
  const top = above >= 0 ? above : point.y + point.r + padding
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
  extra: { marked: string | null; hovered: string | null; placeOf: (subject: Subject) => Spot },
): void {
  const points = pointsByAddress(layout)
  const regionColours = coloursByRegion(layout, colours)
  const places: Places = Object.fromEntries(layout.regions.map(({ key, colour }) => [key, colour]))
  const colourOfTopic = (topic: string) =>
    regionColours.get(regionOfTopic(places, topic)) ?? colours.outline
  const isExperience = ({ address }: Subject) => /^(e-|stand:)/.test(address)

  const drawLinks = () => {
    ctx.strokeStyle = colours.glow
    ctx.lineWidth = 1.5
    for (const { a, b } of layout.links) {
      const [from, to] = [points.get(a), points.get(b)]
      const [one, other] = [scene.points.get(a), scene.points.get(b)]
      // What is linked to a glowing point has light too, so a link with a dark end has none.
      if (!from || !to || !one || !other) continue
      ctx.globalAlpha = 0.6 * Math.max(one.glow, other.glow)
      line(ctx, from, to)
    }
  }

  const drawLit = (spot: Spot, r: number, { glow, flash, stopped }: PointLight) => {
    const colour = stopped ? colours.stopped : colours.glow
    drawGlow(ctx, spot, r + 6 + 14 * glow, colour, 0.8 * glow)
    if (flash > 0) drawGlow(ctx, spot, r + 20 + 30 * (1 - flash), colours.flash, flash)
  }

  onMap(ctx, view, () => {
    if (scene.sleep !== null) {
      ctx.globalAlpha = 0.4
      ctx.fillStyle = colours.ground
      ctx.fillRect(0, 0, MAP.width, MAP.height)
      const { sleep } = scene
      const rings = Array.from({ length: RINGS }, (_, i) => (sleep * 2 + i / RINGS) % 1)
      drawRings(ctx, colours.regions[0] ?? colours.text, 10, 0.5, rings)
    }

    for (const [topic, strength] of scene.pulses) {
      const key = regionOfTopic(places, topic)
      const region = layout.regions.find((held) => held.key === key)
      if (region === undefined) continue
      ellipse(ctx, region)
      ctx.fillStyle = colours.glow
      ctx.globalAlpha = 0.3 * strength
      ctx.fill()
      ctx.strokeStyle = colours.glow
      ctx.lineWidth = 3
      ctx.globalAlpha = strength
      ctx.stroke()
    }

    if (scene.wave !== null) drawRings(ctx, colours.glow, 14, 0.7, [scene.wave])

    drawLinks()

    for (const [address, light] of scene.points) {
      const point = points.get(address)
      if (point === undefined) continue
      drawLit(point, point.r, light)
      shape(ctx, point, point.r, point.entry.type === 'experience')
      ctx.globalAlpha = 1
      ctx.fillStyle = regionColours.get(point.region) ?? colours.outline
      ctx.fill()
      ctx.globalAlpha = light.glow
      ctx.fillStyle = light.stopped ? colours.stopped : colours.glow
      ctx.fill()
      ctx.globalAlpha = light.flash
      ctx.fillStyle = colours.flash
      ctx.fill()
      ctx.globalAlpha = 1
      if (point.entry.pinned) drawPin(ctx, point, colours)
    }

    for (const subject of scene.gone) {
      const spot = extra.placeOf(subject)
      const light = scene.points.get(subject.address)
      if (light !== undefined) drawLit(spot, GONE_RADIUS, light)
      shape(ctx, spot, GONE_RADIUS, isExperience(subject))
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
      shape(ctx, spot, GONE_RADIUS, isExperience(subject))
      ctx.globalAlpha = 1 - progress
      ctx.fillStyle = colourOfTopic(subject.topic)
      ctx.fill()
      ctx.strokeStyle = colours.text
      ctx.lineWidth = 1.5
      ctx.stroke()
    }

    ctx.globalAlpha = 1
    const marked = extra.marked === null ? undefined : points.get(extra.marked)
    if (marked !== undefined) {
      circle(ctx, marked, marked.r + 6)
      ctx.strokeStyle = colours.mark
      ctx.lineWidth = 3
      ctx.stroke()
    }
    const hovered = extra.hovered === null ? undefined : points.get(extra.hovered)
    if (hovered !== undefined) drawHovered(ctx, hovered, colours, view)
  })
}
