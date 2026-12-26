import { afterEach, describe, expect, it, vi } from 'vitest'
import type { CliResult } from '../../shared/transport.ts'
import {
  barsOf,
  boundsOf,
  dayOfTime,
  HOUR_MS,
  mergeLive,
  rangeOf,
  readDay,
  type Happening,
} from './brain-day.ts'
import { fakeEvent } from './fake-brain.ts'
import { fakeTransport } from './fake-transport.ts'

const DAY = '2026-01-31'

// A local time of the day, so that the tests hold in every time zone.
const at = (hour: number, minute = 0, date = 31) => new Date(2026, 0, date, hour, minute).getTime()
const NEXT_DAY = at(12, 0, 32)

const eventAt = (time: number, id = 'f-1') =>
  fakeEvent('used', { at: new Date(time).toISOString(), id })

const happening = (time: number, id?: string): Happening => ({ event: eventAt(time, id), at: time })

function answering(result: Partial<CliResult>) {
  const calls: unknown[][] = []
  const transport = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
    cli: (binary, args) => {
      calls.push([binary, ...args])
      return { code: 0, stdout: '', stderr: '', ...result }
    },
  })
  return { transport, calls }
}

afterEach(() => {
  vi.unstubAllEnvs()
})

describe('the days', () => {
  it('names the local day of a time', () => {
    expect(dayOfTime(at(0))).toBe(DAY)
    expect(dayOfTime(at(24) - 1)).toBe(DAY)
    expect(dayOfTime(at(24))).toBe('2026-02-01')
  })

  it('goes from midnight to midnight, also over the end of a month', () => {
    expect(boundsOf(DAY)).toEqual({ start: at(0), end: new Date(2026, 1, 1).getTime() })
  })

  it.each([
    ['2026-03-29', 23],
    ['2026-10-25', 25],
  ])('gives %s, when the clock changes, %i hours', (day, hours) => {
    vi.stubEnv('TZ', 'Europe/Zurich')
    const { start, end } = boundsOf(day)
    expect((end - start) / HOUR_MS).toBe(hours)
  })
})

describe('readDay', () => {
  const NOTHING = { happenings: [], forgotten: new Set() }

  it('keeps a done intention with its experience, and does not take it for forgotten', async () => {
    const done = fakeEvent('done', { at: new Date(at(10)).toISOString(), id: 'i-1', other: 'e-1' })
    const { transport } = answering({ stdout: `${JSON.stringify(done)}\n` })
    expect(await readDay(transport, DAY)).toEqual({
      happenings: [{ event: done, at: at(10) }],
      forgotten: new Set(),
    })
  })

  it('asks from one hour before the day, in UTC without fractions', async () => {
    vi.stubEnv('TZ', 'Europe/Zurich')
    const { transport, calls } = answering({})
    expect(await readDay(transport, DAY)).toEqual(NOTHING)
    expect(calls).toEqual([
      ['synapse', 'brain', 'log', '--since', '2026-01-30T22:00:00Z', '--format', 'json'],
    ])
  })

  it('gives the events oldest first, without broken lines and the next day', async () => {
    const lines = [
      JSON.stringify(eventAt(at(10), 'f-2')),
      '{"at": "2026-01-31T1',
      JSON.stringify({ at: eventAt(at(10)).at, event: 'used' }),
      JSON.stringify({ ...eventAt(at(10)), at: 'some time' }),
      JSON.stringify(eventAt(at(-1), 'f-1')),
      JSON.stringify(eventAt(at(24) - 1, 'f-3')),
      JSON.stringify(eventAt(at(24), 'f-4')),
    ]
    const { transport } = answering({ stdout: `${lines.join('\n')}\n` })
    expect((await readDay(transport, DAY)).happenings).toEqual([
      happening(at(-1), 'f-1'),
      happening(at(10), 'f-2'),
      happening(at(24) - 1, 'f-3'),
    ])
  })

  it('names what was forgotten on the day and after it', async () => {
    const forgottenAt = (time: number, id: string) =>
      fakeEvent('forgotten', { at: new Date(time).toISOString(), id })
    const lines = [
      eventAt(at(10), 'e-1'),
      forgottenAt(at(11), 'e-2'),
      forgottenAt(NEXT_DAY, 'e-1'),
    ].map((event) => JSON.stringify(event))
    const { transport } = answering({ stdout: `${lines.join('\n')}\n` })
    const { happenings, forgotten } = await readDay(transport, DAY)
    expect(happenings.map(({ event }) => event.id)).toEqual(['e-1', 'e-2'])
    expect(forgotten).toEqual(new Set(['e-1', 'e-2']))
  })

  it('throws what the command said', async () => {
    const said = answering({ code: 1, stderr: 'synapse brain: no record\n' })
    await expect(readDay(said.transport, DAY)).rejects.toThrow('synapse brain: no record')
    const silent = answering({ code: 1 })
    await expect(readDay(silent.transport, DAY)).rejects.toThrow('brain log failed')
  })

  it('gives nothing when the brain is switched off', async () => {
    const stderr = 'synapse brain: switched off (SYNAPSE_BRAIN)\n'
    expect(await readDay(answering({ code: 1, stderr }).transport, DAY)).toEqual(NOTHING)
  })
})

describe('mergeLive', () => {
  it('adds the live ones that the read does not have', () => {
    const read = [happening(at(9), 'f-1'), happening(at(10), 'f-2')]
    const inBoth = { ...happening(at(10), 'f-2'), at: at(10) + 400 }
    const later = happening(at(11), 'f-3')
    expect(mergeLive(read, [inBoth, later])).toEqual([...read, later])
  })
})

describe('rangeOf', () => {
  it('goes to the full hour after now when it is today', () => {
    const range = rangeOf(DAY, [happening(at(8, 20)), happening(at(9, 5))], at(14, 10))
    expect(range).toEqual({ start: at(8), end: at(15) })
  })

  it('goes to the full hour after the last event on an earlier day', () => {
    const range = rangeOf(DAY, [happening(at(8)), happening(at(12))], NEXT_DAY)
    expect(range).toEqual({ start: at(8), end: at(13) })
  })

  it('leaves out what was before the day', () => {
    const range = rangeOf(DAY, [happening(at(-1, 30)), happening(at(15, 30))], NEXT_DAY)
    expect(range).toEqual({ start: at(13), end: at(16) })
  })

  it('has 3 hours up to the hour after now, or the working day, without events', () => {
    expect(rangeOf(DAY, [], at(14, 10))).toEqual({ start: at(12), end: at(15) })
    expect(rangeOf(DAY, [], at(0, 10))).toEqual({ start: at(0), end: at(3) })
    expect(rangeOf(DAY, [], NEXT_DAY)).toEqual({ start: at(9), end: at(18) })
  })

  it('grows to the right for one event just after midnight', () => {
    expect(rangeOf(DAY, [happening(at(0, 5))], NEXT_DAY)).toEqual({ start: at(0), end: at(3) })
  })

  it('ends with the day', () => {
    expect(rangeOf(DAY, [happening(at(23, 59))], NEXT_DAY)).toEqual({ start: at(21), end: at(24) })
  })
})

describe('barsOf', () => {
  it('counts the events in each 15 minutes of the range', () => {
    const times = [at(8, 59), at(9), at(9, 14), at(9, 15), at(11, 59), at(12)]
    const bars = barsOf(
      times.map((time) => happening(time)),
      { start: at(9), end: at(12) },
    )
    expect(bars).toEqual([2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1])
  })
})
