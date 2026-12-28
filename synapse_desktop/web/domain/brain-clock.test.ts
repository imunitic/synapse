import { describe, expect, it } from 'vitest'
import { pause, play, settle, speedOf, stillAt, timeOf, type Clock } from './brain-clock.ts'
import { HOUR_MS, PLAY_MS, type DayRange } from './brain-day.ts'

const start = new Date(2026, 0, 31, 9).getTime()
const range: DayRange = { start, end: start + 10 * HOUR_MS }
// Long after the day, and during it.
const LATER = start + 100 * HOUR_MS
const DURING = start + 4.5 * HOUR_MS

const LIVE: Clock = { mode: 'live' }
const still = (at: number): Clock => ({ mode: 'still', at, isAtEnd: false })
const atEnd = (at: number): Clock => ({ mode: 'still', at, isAtEnd: true })

describe('the shown time', () => {
  it('is now while it is live', () => {
    expect(timeOf(LIVE, range, DURING)).toBe(DURING)
    expect(timeOf(LIVE, range, LATER)).toBe(range.end)
  })

  it('is the chosen one, but not after the end or after now', () => {
    expect(timeOf(still(start + HOUR_MS), range, LATER)).toBe(start + HOUR_MS)
    expect(timeOf(still(range.end + 1), range, LATER)).toBe(range.end)
    expect(timeOf(still(range.end), range, DURING)).toBe(DURING)
  })

  it('is in the middle after half of the play', () => {
    const clock = play(LIVE, range, LATER)
    expect(timeOf(clock, range, LATER)).toBe(start)
    expect(timeOf(clock, range, LATER + PLAY_MS / 2)).toBe(start + 5 * HOUR_MS)
  })

  it('is not before the start of the play when now was read before it', () => {
    expect(timeOf(play(LIVE, range, LATER), range, LATER - 500)).toBe(start)
  })
})

describe('the speed', () => {
  it('shows the whole range in the time of a play, and is 1 else', () => {
    expect(speedOf(play(LIVE, range, LATER), range)).toBe((10 * HOUR_MS) / PLAY_MS)
    expect(speedOf(LIVE, range)).toBe(1)
    expect(speedOf(still(start), range)).toBe(1)
  })
})

describe('the end of the play', () => {
  it('stands still at the end of the range, and not before', () => {
    const clock = play(LIVE, range, LATER)
    expect(settle(clock, range, LATER + PLAY_MS - 100)).toBe(clock)
    expect(settle(clock, range, LATER + PLAY_MS)).toEqual(atEnd(range.end))
  })

  it('stands still at now when the day is not over', () => {
    const now = DURING + PLAY_MS / 2
    expect(settle(play(LIVE, range, DURING), range, now)).toEqual(atEnd(now))
  })

  it('changes nothing when it does not play', () => {
    expect(settle(LIVE, range, LATER)).toBe(LIVE)
    const chosen = still(range.end)
    expect(settle(chosen, range, LATER)).toBe(chosen)
  })
})

describe('pause and play', () => {
  it('goes on where it was paused', () => {
    const paused = pause(play(LIVE, range, LATER), range, LATER + PLAY_MS / 2)
    expect(paused).toEqual(still(start + 5 * HOUR_MS))
    const again = play(paused, range, LATER + 2 * PLAY_MS)
    expect(timeOf(again, range, LATER + 2 * PLAY_MS)).toBe(start + 5 * HOUR_MS)
    expect(timeOf(again, range, LATER + 2.25 * PLAY_MS)).toBe(start + 7.5 * HOUR_MS)
  })

  it('leaves a clock that does not play as it is', () => {
    expect(pause(LIVE, range, LATER)).toBe(LIVE)
  })

  it('begins from the start when it is live or at the end', () => {
    const fromStart = { mode: 'playing', from: start, began: LATER }
    expect(play(LIVE, range, LATER)).toEqual(fromStart)
    expect(play(still(range.end), range, LATER)).toEqual(fromStart)
    expect(play(still(DURING), range, DURING)).toEqual({ ...fromStart, began: DURING })
  })

  it('begins from the start again some time after today was played to its end', () => {
    const over = DURING + PLAY_MS
    const ended = settle(play(LIVE, range, DURING), range, over)
    const again = play(ended, range, over + 5000)
    expect(again).toEqual({ mode: 'playing', from: start, began: over + 5000 })
  })

  it('begins from the start some time after the slider was put at the end of today', () => {
    const later = DURING + 5 * 60_000
    const fromStart = { mode: 'playing', from: start, began: later }
    expect(play(stillAt(range.end, range, DURING), range, later)).toEqual(fromStart)
    // The last step of the slider before now.
    expect(play(stillAt(DURING - 59_000, range, DURING), range, later)).toEqual(fromStart)
  })

  it('goes on from a time that is not the end', () => {
    const chosen = stillAt(start + HOUR_MS, range, DURING)
    expect(chosen).toEqual(still(start + HOUR_MS))
    expect(timeOf(play(chosen, range, DURING), range, DURING)).toBe(start + HOUR_MS)
  })
})
