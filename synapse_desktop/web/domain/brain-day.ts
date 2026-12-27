// What happened in the brain on one day, and how much of it in each quarter of an hour.

import { brainEventSchema, type BrainEvent } from '../../shared/brain.ts'
import type { Transport } from '../../shared/transport.ts'
import { failure } from './brain.ts'

export const HOUR_MS = 3_600_000
// The step of the slider of the day.
export const MINUTE_MS = 60_000
export const BAR_MS = 900_000
// How long the day takes when it is played.
export const PLAY_MS = 30_000
const MIN_RANGE_MS = 3 * HOUR_MS

// A brain event with the time it is shown at.
export interface Happening {
  event: BrainEvent
  // When its light begins, as `Date.now()` counts: the arrival of a live one, else its own time.
  at: number
}

// The part of a day that is shown.
export interface DayRange {
  start: number
  end: number
}

// The local day, as `2026-01-31`.
export function dayOfTime(at: number): string {
  const time = new Date(at)
  const pad = (n: number, length: number) => String(n).padStart(length, '0')
  return `${pad(time.getFullYear(), 4)}-${pad(time.getMonth() + 1, 2)}-${pad(time.getDate(), 2)}`
}

function timeInDay(day: string, daysLater: number, hour: number): number {
  const [year = NaN, month = NaN, date = NaN] = day.split('-').map(Number)
  return new Date(year, month - 1, date + daysLater, hour).getTime()
}

// Its first millisecond and that of the next day, which are 23 or 25 hours apart when the clock
// changes.
export function boundsOf(day: string): { start: number; end: number } {
  return { start: timeInDay(day, 0, 0), end: timeInDay(day, 1, 0) }
}

function happeningOf(line: string): Happening | null {
  let json: unknown
  try {
    json = JSON.parse(line)
  } catch {
    return null
  }
  const parsed = brainEventSchema.safeParse(json)
  if (!parsed.success) return null
  const at = Date.parse(parsed.data.at)
  return Number.isNaN(at) ? null : { event: parsed.data, at }
}

// What was read of a day.
export interface DayRead {
  // From one hour before the day until its end, the oldest first. The hour before is there because
  // a glow lasts an hour.
  happenings: Happening[]
  // The ids that were forgotten in that time or after it, until now.
  forgotten: ReadonlySet<string>
}

// The ids that these events forgot.
export function forgottenIn(happenings: readonly Happening[]): Set<string> {
  return new Set(
    happenings.filter(({ event }) => event.event === 'forgotten').map(({ event }) => event.id),
  )
}

// Throws what the command said when it fails.
export async function readDay(transport: Transport, day: string): Promise<DayRead> {
  const { start, end } = boundsOf(day)
  const since = new Date(start - HOUR_MS).toISOString().replace(/\.\d+Z$/, 'Z')
  const result = await transport.cli('synapse', [
    'brain',
    'log',
    '--since',
    since,
    '--format',
    'json',
  ])
  if (result.code !== 0) {
    if (result.stderr.includes('switched off')) return { happenings: [], forgotten: new Set() }
    throw failure('log', result.stderr)
  }
  const read = result.stdout
    .split('\n')
    .map(happeningOf)
    .filter((happening) => happening !== null)
  return {
    happenings: read.filter(({ at }) => at < end).sort((a, b) => a.at - b.at),
    forgotten: forgottenIn(read),
  }
}

// The answer of a read, and after it the live ones that came while it ran and are not in it.
export function mergeLive(read: readonly Happening[], live: readonly Happening[]): Happening[] {
  const known = new Set(read.map(({ event }) => JSON.stringify(event)))
  return [...read, ...live.filter(({ event }) => !known.has(JSON.stringify(event)))]
}

// The full hour of the local clock at or before the time.
function hourOf(at: number): number {
  const time = new Date(at)
  return at - time.getMinutes() * MINUTE_MS - time.getSeconds() * 1000 - time.getMilliseconds()
}

// From the hour of the first event of the day to the end of the hour of the last one, or of `now`
// when it is today. It has at least 3 hours, and for that grows to the left before the right.
export function rangeOf(day: string, happenings: readonly Happening[], now: number): DayRange {
  const bounds = boundsOf(day)
  const isToday = dayOfTime(now) === day
  const times = happenings.map(({ at }) => at).filter((at) => at >= bounds.start && at < bounds.end)
  if (isToday) times.push(now)
  if (times.length === 0) return { start: timeInDay(day, 0, 9), end: timeInDay(day, 0, 18) }

  const first = times.reduce((a, b) => Math.min(a, b))
  const last = times.reduce((a, b) => Math.max(a, b))
  const lastEnd = Math.min(hourOf(last) + HOUR_MS, bounds.end)
  const start = Math.max(Math.min(hourOf(first), lastEnd - MIN_RANGE_MS), bounds.start)
  return { start, end: Math.min(Math.max(lastEnd, start + MIN_RANGE_MS), bounds.end) }
}

// The number of events in each 15 minutes of the range.
export function barsOf(happenings: readonly Happening[], range: DayRange): number[] {
  const bars = new Array<number>(Math.ceil((range.end - range.start) / BAR_MS)).fill(0)
  for (const { at } of happenings) {
    if (at < range.start || at >= range.end) continue
    const bar = Math.floor((at - range.start) / BAR_MS)
    bars[bar] = (bars[bar] ?? 0) + 1
  }
  return bars
}
