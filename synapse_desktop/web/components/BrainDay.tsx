// The day of the brain's map: its activity over time, and the time shown.

import { useMemo, useRef, useState, type ReactNode } from 'react'
import { barsOf, HOUR_MS, MINUTE_MS, type DayRange, type Happening } from '../domain/brain-day.ts'
import { formatTimeOfDay } from '../domain/format.ts'
import type { LoadState } from '../state/useLoad.ts'

const BARS_IN_HOUR = 4
// Up to this many hours each has its time under the bars, and else each third.
const FEW_HOURS = 6
// Before the brain there was nothing. It also keeps a year that is being typed from being read.
const FIRST_DAY = '2000-01-01'

const timeText = (at: number) => formatTimeOfDay(new Date(at))

function DayField({
  day,
  today,
  onDay,
}: {
  day: string
  today: string
  onDay: (day: string) => void
}) {
  // What is typed while it is no day that can be shown.
  const [draft, setDraft] = useState<string | null>(null)
  return (
    <label className="row">
      Day
      <input
        type="date"
        min={FIRST_DAY}
        max={today}
        value={draft ?? day}
        onChange={({ target: { value } }) => {
          const canBeShown = value >= FIRST_DAY && value <= today
          setDraft(canBeShown ? null : value)
          if (canBeShown && value !== day) onDay(value)
        }}
        onBlur={() => setDraft(null)}
      />
    </label>
  )
}

function Hours({ range }: { range: DayRange }) {
  const length = range.end - range.start
  const hours = Array.from({ length: length / HOUR_MS + 1 }, (_, i) => range.start + i * HOUR_MS)
  const shown = hours.filter(
    (at) => length <= FEW_HOURS * HOUR_MS || new Date(at).getHours() % 3 === 0,
  )
  return (
    <svg className="brain-hours" aria-hidden="true">
      {shown.map((at) => (
        <text
          key={at}
          x={`${(100 * (at - range.start)) / length}%`}
          y="12"
          textAnchor={at === range.start ? 'start' : at === range.end ? 'end' : 'middle'}
        >
          {timeText(at)}
        </text>
      ))}
    </svg>
  )
}

function Bars({ bars }: { bars: readonly number[] }) {
  const most = Math.max(1, ...bars)
  const width = 100 / bars.length
  return bars.map((count, i) => {
    const height = (100 * count) / most
    return (
      count > 0 && (
        <rect
          key={i}
          x={`${(i + 0.1) * width}%`}
          y={`${100 - height}%`}
          width={`${0.8 * width}%`}
          height={`${height}%`}
        />
      )
    )
  })
}

// The bars in words.
function EventsByHour({ bars, range }: { bars: readonly number[]; range: DayRange }) {
  const hours = Array.from({ length: Math.ceil(bars.length / BARS_IN_HOUR) }, (_, hour) => ({
    at: range.start + hour * HOUR_MS,
    count: bars
      .slice(hour * BARS_IN_HOUR, (hour + 1) * BARS_IN_HOUR)
      .reduce((sum, count) => sum + count, 0),
  }))
  return (
    <ul className="visually-hidden" aria-label="Events by hour">
      {hours
        .filter(({ count }) => count > 0)
        .map(({ at, count }) => (
          <li key={at}>
            {timeText(at)}: {count} {count === 1 ? 'event' : 'events'}
          </li>
        ))}
    </ul>
  )
}

function Timeline({
  happenings,
  range,
  time,
  onTime,
}: {
  happenings: readonly Happening[]
  range: DayRange
  time: number
  onTime: (time: number) => void
}) {
  const bars = useMemo(() => barsOf(happenings, range), [happenings, range])
  const at = `${(100 * (time - range.start)) / (range.end - range.start)}%`
  return (
    <div>
      <div className="brain-bars">
        <svg aria-hidden="true">
          <Bars bars={bars} />
          <line x1={at} x2={at} y1="0" y2="100%" />
        </svg>
        <input
          type="range"
          aria-label="Time of the day"
          aria-valuetext={timeText(time)}
          min={range.start}
          max={range.end}
          step={MINUTE_MS}
          value={range.start + Math.floor((time - range.start) / MINUTE_MS) * MINUTE_MS}
          onChange={(event) => onTime(event.target.valueAsNumber)}
        />
      </div>
      <Hours range={range} />
      <EventsByHour bars={bars} range={range} />
    </div>
  )
}

// The activity of a day as bars, with the shown time over them, which can be moved and played.
export function BrainDay({
  day,
  today,
  state,
  range,
  time,
  live,
  playing,
  onDay,
  onTime,
  onPlay,
  onPause,
  onNow,
}: {
  day: string
  today: string
  state: LoadState<readonly Happening[]>
  range: DayRange
  time: number
  live: boolean
  playing: boolean
  onDay: (day: string) => void
  onTime: (time: number) => void
  onPlay: () => void
  onPause: () => void
  onNow: () => void
}): ReactNode {
  const playButton = useRef<HTMLButtonElement>(null)
  return (
    <section className="card" aria-label="The day">
      <div className="row brain-day-head">
        <DayField day={day} today={today} onDay={onDay} />
        <button
          ref={playButton}
          className="secondary"
          disabled={state.status !== 'ready'}
          onClick={playing ? onPause : onPlay}
        >
          {playing ? 'Pause' : 'Play the day'}
        </button>
        {!live && (
          <button
            className="secondary"
            onClick={() => {
              // This button goes away, and the focus would go with it.
              playButton.current?.focus()
              onNow()
            }}
          >
            Now
          </button>
        )}
        <span className="muted">{live ? 'Live' : timeText(time)}</span>
      </div>
      {state.status === 'loading' && <p className="muted">Loading…</p>}
      {state.status === 'failed' && <p role="alert">Could not read the day: {state.error}</p>}
      {state.status === 'ready' && (
        <Timeline happenings={state.data} range={range} time={time} onTime={onTime} />
      )}
    </section>
  )
}
