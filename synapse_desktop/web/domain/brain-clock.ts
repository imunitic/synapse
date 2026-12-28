// Which time of the day the map of the brain shows: now, a chosen one, or one that runs while the
// day is played.

import { MINUTE_MS, PLAY_MS, type DayRange } from './brain-day.ts'

// The time of the day the brain map shows: now, a chosen moment, or the day playing.
export type Clock =
  | { mode: 'live' }
  // `isAtEnd` when it was put at the end of what there was then. The end of today moves on, so the
  // time alone does not tell it later.
  | { mode: 'still'; at: number; isAtEnd: boolean }
  // A time of the day, and `Date.now()` when it began to play from there.
  | { mode: 'playing'; from: number; began: number }

// How many milliseconds of the day pass in one.
export function speedOf(clock: Clock, range: DayRange): number {
  return clock.mode === 'playing' ? (range.end - range.start) / PLAY_MS : 1
}

function endOf(range: DayRange, now: number): number {
  return Math.min(range.end, now)
}

// Stands still at a time. In the last minute, the step of the slider, it is at the end.
export function stillAt(at: number, range: DayRange, now: number): Clock {
  const end = endOf(range, now)
  return { mode: 'still', at: Math.min(at, end), isAtEnd: at > end - MINUTE_MS }
}

// The shown time, never after the end of the range, nor after `now`.
export function timeOf(clock: Clock, range: DayRange, now: number): number {
  const end = endOf(range, now)
  switch (clock.mode) {
    case 'live':
      return end
    case 'still':
      return Math.min(clock.at, end)
    case 'playing': {
      // `now` can be from just before the start, when it is only read now and then.
      const played = Math.max(0, now - clock.began) * speedOf(clock, range)
      return Math.min(clock.from + played, end)
    }
  }
}

// Goes on from the shown time, and from the start of the range when it is live or at the end.
export function play(clock: Clock, range: DayRange, now: number): Clock {
  const time = timeOf(clock, range, now)
  const isAtEnd =
    clock.mode === 'live' || (clock.mode === 'still' && clock.isAtEnd) || time >= endOf(range, now)
  return { mode: 'playing', from: isAtEnd ? range.start : time, began: now }
}

// Stops the playing at the moment it has reached; a clock that does not play stays as it is.
export function pause(clock: Clock, range: DayRange, now: number): Clock {
  return clock.mode === 'playing' ? stillAt(timeOf(clock, range, now), range, now) : clock
}

// Stands still when the day was played to its end, and is the same clock before that.
export function settle(clock: Clock, range: DayRange, now: number): Clock {
  const isOver = timeOf(clock, range, now) >= endOf(range, now)
  return isOver ? pause(clock, range, now) : clock
}
