// The diagram of a pipeline.

import type { KeyboardEvent } from 'react'
import {
  fitText,
  NODE_HEIGHT,
  NODE_PADDING,
  PIPELINE_ICON_ROOM,
  type Graph,
  type GraphNode,
  type MeasureText,
} from '../domain/graph.ts'
import { choiceText } from '../domain/pipelines.ts'
import { measureGraphText } from './measure-text.ts'
import { PipelineIcon } from './icons.tsx'

// What a pipeline step runs: its pipeline, or the cases it chooses from; null for any other step.
function runsText(node: GraphNode): string | null {
  if (node.choice !== null) return `Runs the pipeline ${choiceText(node.choice)}`
  return node.pipeline === null ? null : `Runs the pipeline ${node.pipeline}`
}

// The steps and edges of a pipeline. A step can be chosen; `subtitles` gives
// each step a second line, and `subtitleLinks` makes a step's second line a link to a run, the
// child run of a pipeline step. A pipeline step's box has the pipeline icon before its title,
// and the box of a step that chooses its pipeline has the cases as its tooltip.
// Handlers stand in their own row: a dashed line joins each to the steps whose own `on_fail`
// names it, and the pipeline's handler says it catches all instead. A second line wider than its
// box is cut with an ellipsis, and the whole of it is the line's tooltip.
export function GraphView({
  graph,
  selected,
  onSelect,
  subtitles,
  subtitleLinks,
  onSubtitleSelect,
  states,
  arcCounts,
  flowCounts,
  caughtBy,
  measure = measureGraphText,
}: {
  graph: Graph
  selected?: string
  onSelect?: (name: string) => void
  subtitles?: Record<string, string>
  // The execution id each linked subtitle opens, by step; `onSubtitleSelect` is given it.
  subtitleLinks?: Record<string, string>
  onSubtitleSelect?: (executionId: string) => void
  // Progress of a run: the state of each step, how many times each edge was
  // taken (by the edge's index) and how many times control fell through from
  // each step to the next. The state is also in the step's subtitle, because a
  // color alone says nothing to everyone.
  states?: Record<string, string>
  arcCounts?: Record<number, number>
  flowCounts?: number[]
  // The handler that caught each step's last caught failure: a failed step says so in place of
  // its subtitle.
  caughtBy?: Record<string, string>
  // How wide a text is drawn; the browser's measure unless a test gives another.
  measure?: MeasureText
}) {
  const sub = (name: string): string | undefined =>
    states?.[name] === 'failed' && caughtBy?.[name] !== undefined
      ? `failed, caught by ${caughtBy[name]}`
      : subtitles?.[name]

  function onKey(event: KeyboardEvent, name: string) {
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault()
      onSelect?.(name)
    }
  }

  function onLinkKey(event: KeyboardEvent, executionId: string) {
    if (event.key === 'Enter') {
      event.preventDefault()
      event.stopPropagation()
      onSubtitleSelect?.(executionId)
    }
  }

  return (
    <svg
      className="graph"
      viewBox={`${graph.left} 0 ${graph.width} ${graph.height}`}
      width={graph.width}
      height={graph.height}
      role="group"
      aria-label="Steps and edges"
    >
      {graph.flows.map((flow, i) => (
        <g
          key={flow.x1}
          className="graph-flow"
          data-taken={flowCounts === undefined ? undefined : (flowCounts[i] ?? 0) > 0}
          aria-hidden="true"
        >
          <line x1={flow.x1} y1={flow.y} x2={flow.x2 - 8} y2={flow.y} />
          <polygon
            points={`${flow.x2},${flow.y} ${flow.x2 - 9},${flow.y - 5} ${flow.x2 - 9},${flow.y + 5}`}
          />
        </g>
      ))}
      {graph.arcs.map((arc) => {
        const taken = arcCounts === undefined ? undefined : (arcCounts[arc.edgeIndex] ?? 0)
        return (
          <g
            key={arc.edgeIndex}
            className="graph-arc"
            data-taken={taken === undefined ? undefined : taken > 0}
          >
            <path d={arc.path} fill="none" />
            <polygon
              points={
                arc.tip.direction === 'down'
                  ? `${arc.tip.x},${arc.tip.y} ${arc.tip.x - 5},${arc.tip.y - 9} ${arc.tip.x + 5},${arc.tip.y - 9}`
                  : `${arc.tip.x},${arc.tip.y} ${arc.tip.x - 5},${arc.tip.y + 9} ${arc.tip.x + 5},${arc.tip.y + 9}`
              }
            />
            <text x={arc.labelX} y={arc.labelY} textAnchor="middle">
              {arc.label}
            </text>
          </g>
        )
      })}
      {graph.catches.map((line) => (
        <g
          key={`${line.from}-${line.to}`}
          className="graph-arc graph-catch"
          data-taken={caughtBy === undefined ? undefined : line.taken}
          aria-hidden="true"
        >
          <path
            d={`M ${line.x1} ${line.y1} L ${line.x2} ${line.y2}`}
            fill="none"
            strokeDasharray="6 4"
          />
        </g>
      ))}
      {graph.nodes.map((node) =>
        node.isEnd ? (
          <g key={node.name} className="graph-end" data-state={states?.[node.name]}>
            <rect x={node.x} y={node.y + 12} width={node.width} height={NODE_HEIGHT - 24} rx={18} />
            <text x={node.x + node.width / 2} y={node.y + NODE_HEIGHT / 2 + 5} textAnchor="middle">
              End
            </text>
          </g>
        ) : (
          <g
            key={node.name}
            className="graph-node"
            data-state={states?.[node.name]}
            role={onSelect ? 'button' : undefined}
            tabIndex={onSelect ? 0 : undefined}
            data-handler={node.handler || undefined}
            aria-label={`${node.handler ? 'Handler' : 'Step'} ${node.name}${sub(node.name) === undefined ? '' : `, ${sub(node.name)}`}`}
            aria-pressed={onSelect ? selected === node.name : undefined}
            onClick={() => onSelect?.(node.name)}
            onKeyDown={(event) => onKey(event, node.name)}
          >
            {node.choice !== null && <title>{runsText(node)}</title>}
            <rect
              x={node.x}
              y={node.y}
              width={node.width}
              height={NODE_HEIGHT}
              rx={8}
              strokeDasharray={node.handler ? '6 4' : undefined}
            />
            {node.catchesAll && (
              <text className="graph-sub" x={node.x} y={node.y - 6}>
                catches all
              </text>
            )}
            {runsText(node) !== null && (
              <g transform={`translate(${node.x + 12} ${node.y + 14})`}>
                <title>{runsText(node)}</title>
                <PipelineIcon />
              </g>
            )}
            <text
              className="graph-name"
              x={node.x + 12 + (runsText(node) === null ? 0 : PIPELINE_ICON_ROOM)}
              y={node.y + 26}
            >
              {node.name}
            </text>
            {sub(node.name) !== undefined &&
              (subtitleLinks?.[node.name] === undefined ||
              onSubtitleSelect === undefined ||
              sub(node.name) !== subtitles?.[node.name] ? (
                <text className="graph-sub" x={node.x + 12} y={node.y + 45}>
                  <title>{sub(node.name)}</title>
                  {fitText(sub(node.name)!, node.width - 2 * NODE_PADDING, measure)}
                </text>
              ) : (
                <text
                  className="graph-sub"
                  x={node.x + 12}
                  y={node.y + 45}
                  role="link"
                  tabIndex={0}
                  textDecoration="underline"
                  style={{ cursor: 'pointer' }}
                  aria-label={`Open the child run: ${sub(node.name)}`}
                  onClick={(event) => {
                    event.stopPropagation()
                    onSubtitleSelect(subtitleLinks[node.name]!)
                  }}
                  onKeyDown={(event) => onLinkKey(event, subtitleLinks[node.name]!)}
                >
                  <title>{sub(node.name)}</title>
                  {fitText(sub(node.name)!, node.width - 2 * NODE_PADDING, measure)}
                </text>
              ))}
          </g>
        ),
      )}
    </svg>
  )
}
