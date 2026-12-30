// What the chart of the personality over time draws, and how the keys move in it. Times are in
// milliseconds. The spans and states are those of the command; here they only get a place.

import { dayOf, type Personality, type Trait } from './personality.ts'

const DAY = 24 * 60 * 60 * 1000
const LEAST_DAYS = 14
const MOST_TICKS = 5
const YEAR_DAYS = 365
const TICK_STEPS = [1, 2, 7, 14, 28, 91, 182, YEAR_DAYS]

export interface ChartRange {
  start: number
  end: number
}

// A time in the personality, a session a trait showed in, or a reset. The label says all of it.
export type Mark =
  | { kind: 'bar'; from: number; to: number; label: string }
  | { kind: 'dot'; at: number; label: string }
  | { kind: 'reset'; at: number; label: string }

// One line of the chart, its marks by time.
export interface ChartRow {
  id: string
  kind: 'resets' | 'seed' | 'in' | 'on_the_way' | 'left'
  name: string
  marks: Mark[]
}

// A mark by its index in its row, and the row by its index in the rows.
export interface MarkPlace {
  row: number
  mark: number
}

// From the seed, or the first session a trait showed in when that is earlier, to now. The sleep also
// reads sessions from before the seed. At least two weeks, so that the first days are not stretched
// over the whole width.
export function chartRange({ seed, traits }: Personality, now: number): ChartRange {
  const times = [
    seed.spans[0]?.from ?? '',
    ...traits.flatMap(({ sightings }) => sightings.map(({ at }) => at)),
  ]
  const start = times
    .map((time) => Date.parse(time))
    .filter((time) => !Number.isNaN(time))
    .reduce((a, b) => Math.min(a, b), now)
  return { start, end: Math.max(now, start + LEAST_DAYS * DAY) }
}

// A bar counts by where it begins.
function timeOf(mark: Mark): number {
  return mark.kind === 'bar' ? mark.from : mark.at
}

// The marks whose times can be read, by time. Marks of one time keep the given order.
function byTime(marks: Mark[]): Mark[] {
  return marks
    .filter(
      (mark) => !Number.isNaN(timeOf(mark)) && !(mark.kind === 'bar' && Number.isNaN(mark.to)),
    )
    .sort((a, b) => timeOf(a) - timeOf(b))
}

function marksOf({ spans, sightings }: Trait, now: number): Mark[] {
  const bars = spans.map(({ from, to }): Mark => {
    const begin = Date.parse(from)
    return {
      kind: 'bar',
      from: begin,
      // The clock of this machine can be behind the one that wrote the time.
      to: to === null ? Math.max(begin, now) : Date.parse(to),
      label:
        to === null
          ? `In the personality since ${dayOf(from)}`
          : `In the personality from ${dayOf(from)} to ${dayOf(to)}`,
    }
  })
  const dots = sightings.map(({ at, harness, session }): Mark => {
    const where = harness === '' ? '' : `${harness}, `
    return { kind: 'dot', at: Date.parse(at), label: `${where}session ${session}, ${dayOf(at)}` }
  })
  return byTime([...bars, ...dots])
}

function resetMarks(resets: Personality['resets']): Mark[] {
  return byTime(
    resets.map(({ at, to }): Mark => {
      const target = to === null ? 'the seed' : `the end of ${to}`
      return { kind: 'reset', at: Date.parse(at), label: `Went back to ${target} on ${dayOf(at)}` }
    }),
  )
}

// The resets, when there are any, the seed, then the traits that are in, on the way and left.
export function chartRows(personality: Personality, now: number): ChartRow[] {
  const { seed, traits, resets } = personality
  const rowsOf = (state: Trait['state']) =>
    traits
      .filter((trait) => trait.state === state)
      .map((trait): ChartRow => ({
        id: trait.id,
        kind: state,
        name: trait.text,
        marks: marksOf(trait, now),
      }))
  const resetRow: ChartRow = {
    id: 'resets',
    kind: 'resets',
    name: 'Resets',
    marks: resetMarks(resets),
  }
  return [
    ...(resets.length === 0 ? [] : [resetRow]),
    { id: seed.id, kind: 'seed', name: 'Seed', marks: marksOf(seed, now) },
    ...rowsOf('in'),
    ...rowsOf('on_the_way'),
    ...rowsOf('left'),
  ]
}

// Where a time is in the range, in percent. A time outside is at the edge.
export function positionOf(at: number, { start, end }: ChartRange): number {
  if (end <= start) return 0
  return Math.min(100, Math.max(0, ((at - start) / (end - start)) * 100))
}

// The days written along the chart, each where it begins, as the days of the stored times (UTC).
export function ticksOf({ start, end }: ChartRange): { at: number; label: string }[] {
  const first = Math.ceil(start / DAY)
  const last = Math.floor(end / DAY)
  const fits = (step: number) => Math.floor((last - first) / step) < MOST_TICKS
  let step = TICK_STEPS.find(fits) ?? YEAR_DAYS
  while (!fits(step)) step += YEAR_DAYS
  const ticks: { at: number; label: string }[] = []
  for (let day = first; day <= last; day += step) {
    ticks.push({ at: day * DAY, label: dayOf(new Date(day * DAY).toISOString()) })
  }
  return ticks
}

const STANDINGS = { in: 'in the personality', on_the_way: 'on the way', left: 'left' }

// A whole row as one sentence, for a screen reader.
export function rowText({ kind, name, marks }: ChartRow): string {
  const title = kind === 'resets' || kind === 'seed' ? name : `"${name}", ${STANDINGS[kind]}`
  if (marks.length === 0) return `${title}.`
  return `${title}: ${marks.map(({ label }) => label).join('; ')}.`
}

function nearest(marks: readonly Mark[], time: number): number {
  const distances = marks.map((mark) => Math.abs(timeOf(mark) - time))
  return distances.indexOf(Math.min(...distances))
}

// Where a key leads from a mark, null when it leads nowhere.
export function nextMark(
  rows: readonly ChartRow[],
  from: MarkPlace,
  key: string,
): MarkPlace | null {
  const marks = rows[from.row]?.marks ?? []
  const current = marks[from.mark]
  if (current === undefined) return null
  const inRow = (mark: number) => (marks[mark] === undefined ? null : { row: from.row, mark })
  const toRow = (step: 1 | -1): MarkPlace | null => {
    for (let row = from.row + step; ; row += step) {
      const there = rows[row]
      if (there === undefined) return null
      if (there.marks.length > 0) return { row, mark: nearest(there.marks, timeOf(current)) }
    }
  }
  switch (key) {
    case 'ArrowLeft':
      return inRow(from.mark - 1)
    case 'ArrowRight':
      return inRow(from.mark + 1)
    case 'ArrowUp':
      return toRow(-1)
    case 'ArrowDown':
      return toRow(1)
    case 'Home':
      return inRow(0)
    case 'End':
      return inRow(marks.length - 1)
    default:
      return null
  }
}
