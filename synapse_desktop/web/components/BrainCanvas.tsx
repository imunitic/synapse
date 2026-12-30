// The map of the brain as a picture. It is drawn again only while something in it changes, and not
// at all while it cannot be seen.

import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type MouseEvent,
  type ReactNode,
} from 'react'
import type { Happening } from '../domain/brain-day.ts'
import { hitTester } from '../domain/brain-hit.ts'
import {
  placeOfGone,
  regionNamedAt,
  viewOf,
  type BrainLayout,
  type MapLink,
  type Region,
} from '../domain/brain-layout.ts'
import { nextDrawIn, sceneAt, type Known, type Look, type Subject } from '../domain/brain-light.ts'
import type { Places } from '../domain/brain-regions.ts'
import { mapLabel } from '../domain/brain-words.ts'
import { usePageVisible } from '../state/page-visible.tsx'
import { currentTheme, onThemeChange } from '../state/theme.ts'
import { coloursOf, drawLight, drawStill, type MapColours } from './brain-drawing.ts'

interface Size {
  width: number
  height: number
}

// What stands still, drawn once, and what it was drawn from.
interface Still {
  canvas: HTMLCanvasElement
  layout: BrainLayout
  key: string
}

function useMatches(query: string): boolean {
  const subscribe = useCallback(
    (onChange: () => void) => {
      const media = window.matchMedia(query)
      media.addEventListener('change', onChange)
      return () => media.removeEventListener('change', onChange)
    },
    [query],
  )
  return useSyncExternalStore(subscribe, () => window.matchMedia(query).matches)
}

function onWindowVisibility(onChange: () => void): () => void {
  document.addEventListener('visibilitychange', onChange)
  return () => document.removeEventListener('visibilitychange', onChange)
}

function useSeen(): boolean {
  const windowVisible = useSyncExternalStore(
    onWindowVisibility,
    () => document.visibilityState === 'visible',
  )
  return usePageVisible() && windowVisible
}

// How many pixels of the screen one of the page has. It changes with the zoom and the screen.
function usePixelRatio(): number {
  const ratio = window.devicePixelRatio
  useMatches(`(resolution: ${ratio}dppx)`)
  return ratio
}

function stillOf(
  before: Still | null,
  layout: BrainLayout,
  colours: MapColours,
  { width, height }: Size,
  ratio: number,
): Still {
  const key = JSON.stringify([colours, width, height, ratio])
  if (before !== null && before.layout === layout && before.key === key) return before
  const canvas = before?.canvas ?? document.createElement('canvas')
  // A new size also clears it.
  canvas.width = Math.round(width * ratio)
  canvas.height = Math.round(height * ratio)
  const ctx = canvas.getContext('2d')
  if (ctx !== null) {
    ctx.scale(ratio, ratio)
    drawStill(ctx, layout, colours, viewOf(width, height))
  }
  return { canvas, layout, key }
}

// The map of the brain drawn on a canvas, with what happens in it; a point can be marked.
export function BrainCanvas({
  layout,
  places,
  happenings,
  known,
  clock,
  playing,
  marked,
  pointed,
  onMark,
}: {
  layout: BrainLayout
  places: Places
  happenings: readonly Happening[]
  known: Known
  // Asked before each drawing. Whether less motion is asked for is known here.
  clock: () => Omit<Look, 'calm'>
  playing: boolean
  marked: string | null
  // The link the card beside the map points at, from the entry on the card.
  pointed: MapLink | null
  onMark: (address: string | null) => void
}): ReactNode {
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const still = useRef<Still | null>(null)
  // Where each point was drawn last, so that what is forgotten fades out there.
  const drawnAt = useRef(new Map<string, { x: number; y: number }>())
  const [size, setSize] = useState<Size>({ width: 0, height: 0 })
  const [hovered, setHovered] = useState<string | null>(null)
  const [named, setNamed] = useState<Region | null>(null)
  const theme = useSyncExternalStore(onThemeChange, currentTheme)
  const calm = useMatches('(prefers-reduced-motion: reduce)')
  const ratio = usePixelRatio()
  const seen = useSeen()
  const hitAt = useMemo(() => hitTester([...layout.points, ...layout.roots]), [layout])

  useEffect(() => {
    const canvas = canvasRef.current
    if (canvas === null) return
    const observer = new ResizeObserver(() => {
      setSize({ width: canvas.clientWidth, height: canvas.clientHeight })
    })
    observer.observe(canvas)
    return () => observer.disconnect()
  }, [])

  useEffect(() => {
    const canvas = canvasRef.current
    const ctx = canvas?.getContext('2d')
    if (!canvas || !ctx || !seen || size.width === 0 || size.height === 0) return
    const colours = coloursOf(canvas)
    const drawn = stillOf(still.current, layout, colours, size, ratio)
    still.current = drawn
    if (canvas.width !== drawn.canvas.width) canvas.width = drawn.canvas.width
    if (canvas.height !== drawn.canvas.height) canvas.height = drawn.canvas.height
    for (const { address, x, y } of layout.points) drawnAt.current.set(address, { x, y })
    const placeOf = ({ address, topic }: Subject) =>
      drawnAt.current.get(address) ?? placeOfGone(layout, places, topic, address)

    let frame: number | undefined
    let timer: ReturnType<typeof setTimeout> | undefined
    const draw = () => {
      const look = { ...clock(), calm }
      const scene = sceneAt(happenings, known, look)
      ctx.setTransform(1, 0, 0, 1, 0, 0)
      ctx.clearRect(0, 0, canvas.width, canvas.height)
      ctx.drawImage(drawn.canvas, 0, 0)
      ctx.scale(ratio, ratio)
      const view = viewOf(size.width, size.height)
      drawLight(ctx, layout, scene, colours, view, { marked, hovered, pointed, named, placeOf })
      const label = mapLabel(layout, scene)
      if (canvas.getAttribute('aria-label') !== label) canvas.setAttribute('aria-label', label)

      const next = playing ? 0 : nextDrawIn(happenings, look)
      if (next === 0) frame = requestAnimationFrame(draw)
      else if (next !== null) timer = setTimeout(draw, next)
    }
    draw()
    return () => {
      if (frame !== undefined) cancelAnimationFrame(frame)
      clearTimeout(timer)
    }
  }, [
    layout,
    places,
    happenings,
    known,
    clock,
    playing,
    marked,
    hovered,
    pointed,
    named,
    size,
    // Which `coloursOf` reads from the page.
    theme,
    calm,
    ratio,
    seen,
  ])

  const placeAt = ({ nativeEvent }: MouseEvent): [number, number] | null => {
    const { scale, left, top } = viewOf(size.width, size.height)
    if (scale === 0) return null
    return [(nativeEvent.offsetX - left) / scale, (nativeEvent.offsetY - top) / scale]
  }
  const point = (event: MouseEvent) => {
    const place = placeAt(event)
    const hit = place && hitAt(...place)
    setHovered(hit)
    setNamed(place === null || hit !== null ? null : regionNamedAt(layout, ...place))
  }

  return (
    <canvas
      ref={canvasRef}
      className="brain-canvas"
      role="img"
      data-over-point={hovered === null ? undefined : ''}
      onMouseMove={point}
      onMouseLeave={() => {
        setHovered(null)
        setNamed(null)
      }}
      onClick={(event) => {
        const place = placeAt(event)
        onMark(place && hitAt(...place))
      }}
    />
  )
}
