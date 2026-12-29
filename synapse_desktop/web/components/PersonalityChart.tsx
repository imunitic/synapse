// The chart of the personality over time: a row for the seed and for each trait, with a bar for
// each time in the personality and a dot for each session it showed in. It is one stop for the Tab
// key, and the arrow keys move in it.

import { useId, useState, type CSSProperties, type KeyboardEvent } from 'react'
import {
  chartRange,
  chartRows,
  nextMark,
  positionOf,
  rowText,
  ticksOf,
  type ChartRange,
  type ChartRow,
  type Mark,
} from '../domain/personality-chart.ts'
import { dayOf, type Personality } from '../domain/personality.ts'
import { ChevronIcon } from './icons.tsx'

// How far apart, in percent, two days are written on one line, so that they do not overlap in a
// narrow page either.
const DAY_ROOM = 30

// A mark by the id of its row, which stays when the rows change.
interface Spot {
  row: string
  mark: number
}

const percent = (value: number): string => `${String(value)}%`

// A written day keeps inside the chart: at the left edge it begins there, at the right it ends.
function dayStyle(at: number, range: ChartRange): CSSProperties {
  const left = positionOf(at, range)
  return { left: percent(left), transform: `translateX(-${percent(left)})` }
}

// The line each position is written on: the first one with room after what is there.
function linesOf(positions: readonly number[]): number[] {
  const ends: number[] = []
  return positions.map((position) => {
    const free = ends.findIndex((end) => position - end >= DAY_ROOM)
    const line = free === -1 ? ends.length : free
    ends[line] = position
    return line
  })
}

function markStyle(mark: Mark, range: ChartRange, line: number): CSSProperties {
  if (mark.kind === 'reset') {
    return { ...dayStyle(mark.at, range), top: `${String(line * 1.25)}rem` }
  }
  if (mark.kind === 'dot') return { left: percent(positionOf(mark.at, range)) }
  const left = positionOf(mark.from, range)
  return { left: percent(left), width: percent(positionOf(mark.to, range) - left) }
}

function Row({
  row,
  range,
  chartId,
  current,
  onHover,
  onFocus,
}: {
  row: ChartRow
  range: ChartRange
  chartId: string
  current: Spot | undefined
  onHover: (spot: Spot | null) => void
  onFocus: (spot: Spot | null) => void
}) {
  const nameId = `${chartId}-${row.id}`
  const lines =
    row.kind === 'resets'
      ? linesOf(row.marks.map((mark) => (mark.kind === 'reset' ? positionOf(mark.at, range) : 0)))
      : []
  const height = Math.max(1, ...lines.map((line) => line + 1)) * 1.25
  return (
    <div className="personality-row" data-kind={row.kind} role="group" aria-labelledby={nameId}>
      <span className="personality-row-name" id={nameId}>
        {row.name}
      </span>
      <div className="personality-track" style={{ height: `${String(height)}rem` }}>
        {row.marks.map((mark, index) => {
          const spot = { row: row.id, mark: index }
          return (
            <button
              key={index}
              id={`${nameId}-${String(index)}`}
              type="button"
              className="personality-mark"
              data-kind={mark.kind}
              style={markStyle(mark, range, lines[index] ?? 0)}
              aria-label={mark.label}
              tabIndex={current?.row === row.id && current.mark === index ? 0 : -1}
              onMouseEnter={() => onHover(spot)}
              onMouseLeave={() => onHover(null)}
              onFocus={() => onFocus(spot)}
              onBlur={() => onFocus(null)}
            >
              {mark.kind === 'reset' && dayOf(new Date(mark.at).toISOString())}
            </button>
          )
        })}
      </div>
    </div>
  )
}

export function PersonalityChart({ personality, now }: { personality: Personality; now: number }) {
  const chartId = useId()
  const [leftOpen, setLeftOpen] = useState(false)
  // Where the Tab key leads: the mark that had the focus last.
  const [last, setLast] = useState<Spot | null>(null)
  const [focused, setFocused] = useState<Spot | null>(null)
  const [hovered, setHovered] = useState<Spot | null>(null)

  const range = chartRange(personality, now)
  const rows = chartRows(personality, now)
  const ticks = ticksOf(range)
  const staying = rows.filter(({ kind }) => kind !== 'left')
  const gone = rows.filter(({ kind }) => kind === 'left')
  const drawn = leftOpen ? [...staying, ...gone] : staying

  const markAt = (spot: Spot | null): Mark | undefined =>
    spot === null ? undefined : drawn.find(({ id }) => id === spot.row)?.marks[spot.mark]
  const first = drawn.find(({ marks }) => marks.length > 0)
  const current =
    last !== null && markAt(last) !== undefined ? last : first && { row: first.id, mark: 0 }
  const told = markAt(hovered) ?? markAt(focused)

  function handleFocus(spot: Spot | null) {
    setFocused(spot)
    if (spot !== null) setLast(spot)
  }

  function handleKeyDown(event: KeyboardEvent) {
    if (focused === null || event.altKey || event.ctrlKey || event.metaKey) return
    const row = drawn.findIndex(({ id }) => id === focused.row)
    const next = nextMark(drawn, { row, mark: focused.mark }, event.key)
    const nextRow = next && drawn[next.row]
    if (!next || !nextRow) return
    event.preventDefault()
    document.getElementById(`${chartId}-${nextRow.id}-${String(next.mark)}`)?.focus()
  }

  const drawRow = (row: ChartRow) => (
    <Row
      key={row.id}
      row={row}
      range={range}
      chartId={chartId}
      current={current}
      onHover={setHovered}
      onFocus={handleFocus}
    />
  )

  return (
    <div className="personality-chart">
      <ul className="visually-hidden" aria-label="The chart in words">
        {drawn.map((row) => (
          <li key={row.id}>{rowText(row)}</li>
        ))}
      </ul>
      <div className="personality-rows" onKeyDown={handleKeyDown}>
        <div className="personality-lines" aria-hidden="true">
          {ticks.map(({ at }) => (
            <span
              key={at}
              className="personality-tick-line"
              style={{ left: percent(positionOf(at, range)) }}
            />
          ))}
          {rows
            .flatMap(({ marks }) => marks)
            .map(
              (mark, index) =>
                mark.kind === 'reset' && (
                  <span
                    key={index}
                    className="personality-reset-line"
                    style={{ left: percent(positionOf(mark.at, range)) }}
                  />
                ),
            )}
        </div>
        {staying.map(drawRow)}
        {gone.length > 0 && (
          <button
            type="button"
            className="card-toggle personality-left"
            aria-expanded={leftOpen}
            onClick={() => setLeftOpen(!leftOpen)}
          >
            <ChevronIcon open={leftOpen} />
            {`Left (${String(gone.length)})`}
          </button>
        )}
        {leftOpen && gone.map(drawRow)}
      </div>
      <div className="personality-days" aria-hidden="true">
        {ticks.map(({ at, label }) => (
          <span key={at} style={dayStyle(at, range)}>
            {label}
          </span>
        ))}
      </div>
      <p className="personality-told" aria-hidden="true">
        {told?.label ?? 'Point at a mark, or move with the arrow keys, to see what it is.'}
      </p>
    </div>
  )
}
