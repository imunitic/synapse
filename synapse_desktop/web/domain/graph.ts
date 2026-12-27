// Where a pipeline's steps and edges go on the page: the steps in a row in the
// order they are declared, the way control moves from one to the next as an
// arrow between neighbours, and every edge as an arc, above the row when it
// leads forward and below it when it leads back. Handlers, the steps an
// `on_fail` names, leave the declared order: they stand in a second row below
// the arcs, an edge out of one is drawn like an edge back, and a dashed line
// joins each step whose own `on_fail` names a handler to it.

import type { PipelineChoice, PipelineDescription } from './pipelines.ts'
import { guardLabel } from './pipelines.ts'

export const NODE_MIN_WIDTH = 150
export const NODE_HEIGHT = 60
const GAP = 56
const MARGIN = 24
const ARC_BASE = 24
const ARC_STEP = 20
const END = 'End'
// Between the arcs below the step row and the row of handlers.
const HANDLER_GAP = 32
// The text is drawn 12 in from a box's left edge, so 12 on each side.
export const NODE_PADDING = 12
// Beside an arc's label, for the halo drawn around its letters.
const LABEL_PADDING = 4
// Before the title of a pipeline step: the icon and the gap after it.
export const PIPELINE_ICON_ROOM = 18

// The width in pixels of a text as it is drawn: 'name' is a step's bold title, 'sub' the smaller line below it.
export type MeasureText = (text: string, kind: 'name' | 'sub') => number

// Text cut to fit Width as drawn in Kind, with an ellipsis where it was cut: the whole text when it
// fits, else its longest start that fits with the ellipsis after it, at least the ellipsis alone.
export function fitText(
  text: string,
  width: number,
  measure: MeasureText,
  kind: 'name' | 'sub' = 'sub',
): string {
  if (measure(text, kind) <= width) return text
  let low = 0
  let high = text.length
  while (low < high) {
    const mid = Math.ceil((low + high) / 2)
    if (measure(text.slice(0, mid).trimEnd() + '…', kind) <= width) low = mid
    else high = mid - 1
  }
  return text.slice(0, low).trimEnd() + '…'
}

// A step, or End, in the drawing of a pipeline.
export interface GraphNode {
  name: string
  // The End marker is not a step.
  isEnd: boolean
  // The pipeline a pipeline step runs as a child run; null for any other step and for End.
  pipeline: string | null
  // The pipelines a step chooses its child run from; null for any other step and for End.
  choice: PipelineChoice | null
  // The step is a handler, in the second row.
  handler: boolean
  // The pipeline's own `on_fail` names it: it catches a failure of any step without its own.
  catchesAll: boolean
  x: number
  y: number
  width: number
}

// The line from one step to the next declared one.
export interface GraphFlow {
  x1: number
  x2: number
  y: number
}

// An edge drawn as an arc.
export interface GraphArc {
  // The edge's position in the description, which is its position in a run's `fired`.
  edgeIndex: number
  path: string
  // The point and direction of the arrowhead.
  tip: { x: number; y: number; direction: 'up' | 'down' }
  label: string
  labelX: number
  labelY: number
}

// The dashed line from a step to the handler its own `on_fail` names.
export interface GraphCatch {
  from: string
  to: string
  x1: number
  y1: number
  x2: number
  y2: number
  // A failure of the step went to this handler in the run.
  taken: boolean
}

// The drawing of a pipeline.
export interface Graph {
  // Where the drawing starts along the row: below zero when a label reaches past the margin there.
  left: number
  width: number
  height: number
  nodes: GraphNode[]
  flows: GraphFlow[]
  arcs: GraphArc[]
  catches: GraphCatch[]
}

// `taken` says how many times a run has taken each edge, by the edge's index; `caughtBy` the
// handler that caught each step's last caught failure, by the step that failed.
export function layoutGraph(
  description: PipelineDescription,
  measure: MeasureText,
  taken: Record<number, number> = {},
  caughtBy: Record<string, string> = {},
): Graph {
  const rowSteps = description.steps.filter((s) => s.handler !== true)
  const handlerSteps = description.steps.filter((s) => s.handler === true)
  // A box is as wide as its title, with the icon of a pipeline step, or its harness, and never
  // narrower than the minimum.
  const widthOf = (step: PipelineDescription['steps'][number]) =>
    Math.max(
      NODE_MIN_WIDTH,
      Math.ceil(
        Math.max(
          measure(step.name, 'name') +
            (step.pipeline == null && step.choice == null ? 0 : PIPELINE_ICON_ROOM),
          measure(step.harness, 'sub'),
        ),
      ) +
        2 * NODE_PADDING,
    )
  const names = rowSteps.map((s) => s.name)
  const widths = rowSteps.map(widthOf)
  const hasEnd = description.edges.some((e) => e.to === END)
  if (hasEnd) {
    names.push(END)
    widths.push(NODE_MIN_WIDTH)
  }
  // The step row is first, then the handlers: an edge out of a handler leads back.
  const rowCount = names.length
  const all = [...names, ...handlerSteps.map((s) => s.name)]
  const allWidths = [...widths, ...handlerSteps.map(widthOf)]
  const isHandler = (i: number) => i >= rowCount
  // Undefined for End.
  const stepAt = (i: number) => (isHandler(i) ? handlerSteps[i - rowCount] : rowSteps[i])
  const indexOf = new Map(all.map((name, i) => [name, i]))

  const edges = description.edges.flatMap((edge) => {
    const from = indexOf.get(edge.from)
    const to = indexOf.get(edge.to)
    // No edge leads to a handler; one that does is not drawn.
    return from === undefined || to === undefined || isHandler(to) ? [] : [{ edge, from, to }]
  })
  const upper = edges.filter((e) => e.to > e.from).length

  // Room above the row for the forward arcs and their labels.
  const top = MARGIN + (upper === 0 ? 0 : ARC_BASE + ARC_STEP * upper)
  // Each row starts at the margin.
  const xs: number[] = []
  all.forEach((_, i) => {
    xs.push(i === 0 || i === rowCount ? MARGIN : xs[i - 1]! + allWidths[i - 1]! + GAP)
  })
  const centre = (i: number) => xs[i]! + allWidths[i]! / 2
  const bottom = top + NODE_HEIGHT
  const lower = edges.length - upper
  const belowArcs = bottom + (lower === 0 ? MARGIN : ARC_BASE + ARC_STEP * lower + MARGIN)
  const handlerTop = belowArcs + HANDLER_GAP

  const nodes = all.map((name, i) => ({
    name,
    isEnd: name === END && hasEnd && i === rowCount - 1,
    pipeline: stepAt(i)?.pipeline ?? null,
    choice: stepAt(i)?.choice ?? null,
    handler: isHandler(i),
    catchesAll: isHandler(i) && description.on_fail === name,
    x: xs[i]!,
    y: isHandler(i) ? handlerTop : top,
    width: allWidths[i]!,
  }))
  const flows = names.slice(0, -1).map((_, i) => ({
    x1: xs[i]! + widths[i]!,
    x2: xs[i + 1]!,
    y: top + NODE_HEIGHT / 2,
  }))

  // Within a direction, a shorter arc goes closer to the row than a longer one,
  // so that the arcs nest and do not cross.
  const lanes = new Map<number, number>()
  for (const forward of [true, false]) {
    edges
      .filter((e) => e.to > e.from === forward)
      .sort(
        (a, b) => Math.abs(a.to - a.from) - Math.abs(b.to - b.from) || a.edge.index - b.edge.index,
      )
      .forEach((e, lane) => lanes.set(e.edge.index, lane))
  }

  // Where an arc meets a step: every arc that meets the same side of the same
  // step in the same way gets its own place along it, and the shortest of them
  // is the furthest toward the other end, so that they do not cross either.
  type End = { node: number; forward: boolean; role: 'out' | 'in' }
  const groups = new Map<string, number[]>()
  const key = (end: End) => `${end.node}:${end.forward}:${end.role}`
  const endsOf = (e: { edge: { index: number }; from: number; to: number }) => {
    const forward = e.to > e.from
    return [
      { node: e.from, forward, role: 'out' as const },
      { node: e.to, forward, role: 'in' as const },
    ]
  }
  for (const e of edges) {
    for (const end of endsOf(e))
      groups.set(key(end), [...(groups.get(key(end)) ?? []), e.edge.index])
  }
  const place = (end: End, edgeIndex: number, towards: 1 | -1): number => {
    const sharing = (groups.get(key(end)) ?? []).sort(
      (a, b) => (lanes.get(a) ?? 0) - (lanes.get(b) ?? 0),
    )
    const rank = sharing.indexOf(edgeIndex)
    const offset = 12 + 10 * (sharing.length - 1 - rank) + (end.role === 'in' ? 5 : 0)
    return centre(end.node) + towards * offset
  }

  const arcs = edges.map((e): GraphArc => {
    const { edge, from, to } = e
    const count = taken[edge.index] ?? 0
    const parts = [
      guardLabel(edge.guard),
      edge.max_iterations === null ? null : `max ${edge.max_iterations}`,
      edge.while_decreasing ? `while ${edge.while_decreasing} falls` : null,
      edge.max_extensions ? `${edge.max_extensions} more on yes` : null,
      edge.ask ? 'asks first' : null,
      count > 0 ? `taken ${count}×` : null,
    ]
    const label = parts.filter((p) => p !== null).join(' · ')
    const lane = lanes.get(edge.index) ?? 0
    const [out, into] = endsOf(e) as [End, End]
    if (to > from) {
      const y = top - ARC_BASE - ARC_STEP * lane
      const x1 = place(out, edge.index, 1)
      const x2 = place(into, edge.index, -1)
      return {
        edgeIndex: edge.index,
        path: `M ${x1} ${top} V ${y} H ${x2} V ${top}`,
        tip: { x: x2, y: top, direction: 'down' },
        label,
        labelX: (x1 + x2) / 2,
        // On the line, which the label's halo breaks.
        labelY: y + 4,
      }
    }
    const y = bottom + ARC_BASE + ARC_STEP * lane
    const x1 = place(out, edge.index, -1)
    const x2 = place(into, edge.index, 1)
    // An edge out of a handler starts at the top of its box, in the row below.
    const start = isHandler(from) ? handlerTop : bottom
    return {
      edgeIndex: edge.index,
      path: `M ${x1} ${start} V ${y} H ${x2} V ${bottom}`,
      tip: { x: x2, y: bottom, direction: 'up' },
      label,
      labelX: (x1 + x2) / 2,
      labelY: y + 4,
    }
  })

  // A step's own `on_fail` joins it to its handler; the pipeline's handler gets no lines.
  const catches = rowSteps.flatMap((step): GraphCatch[] => {
    const from = indexOf.get(step.name)
    const to = step.on_fail == null ? undefined : indexOf.get(step.on_fail)
    if (from === undefined || to === undefined || !isHandler(to)) return []
    return [
      {
        from: step.name,
        to: all[to]!,
        x1: centre(from),
        y1: bottom,
        x2: centre(to),
        y2: handlerTop,
        taken: caughtBy[step.name] === all[to],
      },
    ]
  })

  const rowEnd = (first: number, count: number) =>
    count === 0 ? 2 * MARGIN : xs[first + count - 1]! + allWidths[first + count - 1]! + MARGIN
  const end = Math.max(rowEnd(0, rowCount), rowEnd(rowCount, all.length - rowCount))
  // A label is centred on its arc and can be wider than the room the row leaves for it.
  const labels = arcs.map((arc) => {
    const half = measure(arc.label, 'sub') / 2 + LABEL_PADDING
    return { from: arc.labelX - half, to: arc.labelX + half }
  })
  const left = Math.floor(Math.min(0, ...labels.map((l) => l.from)))
  const right = Math.ceil(Math.max(end, ...labels.map((l) => l.to)))
  return {
    left,
    width: right - left,
    height: all.length === rowCount ? belowArcs : handlerTop + NODE_HEIGHT + MARGIN,
    nodes,
    flows,
    arcs,
    catches,
  }
}
