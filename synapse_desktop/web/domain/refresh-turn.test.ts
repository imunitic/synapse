import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { LEAST_MS, refreshTurn } from './refresh-turn.ts'

beforeEach(() => {
  vi.useFakeTimers()
})

afterEach(() => {
  vi.useRealTimers()
})

describe('refreshTurn', () => {
  it('turns from the click, and for the least time when the reading is quicker', async () => {
    const show = vi.fn()
    refreshTurn(show).click(() => undefined)
    expect(show.mock.calls).toEqual([[true]])
    await vi.advanceTimersByTimeAsync(LEAST_MS - 1)
    expect(show.mock.calls).toEqual([[true]])
    await vi.advanceTimersByTimeAsync(1)
    expect(show.mock.calls).toEqual([[true], [false]])
  })

  it('turns until a longer reading is over', async () => {
    const show = vi.fn()
    let finish = () => {}
    refreshTurn(show).click(() => new Promise<void>((resolve) => (finish = resolve)))
    await vi.advanceTimersByTimeAsync(LEAST_MS * 5)
    expect(show).not.toHaveBeenCalledWith(false)
    finish()
    await vi.advanceTimersByTimeAsync(0)
    expect(show).toHaveBeenLastCalledWith(false)
  })

  it('ends after a reading that failed as after one that succeeded', async () => {
    const show = vi.fn()
    refreshTurn(show).click(() => Promise.reject(new Error('no')))
    await vi.advanceTimersByTimeAsync(LEAST_MS)
    expect(show.mock.calls).toEqual([[true], [false]])
  })

  it('turns until the place is not busy', async () => {
    const show = vi.fn()
    const turn = refreshTurn(show)
    turn.click(() => undefined)
    turn.setBusy(true)
    await vi.advanceTimersByTimeAsync(LEAST_MS * 5)
    expect(show).not.toHaveBeenCalledWith(false)
    turn.setBusy(false)
    expect(show).toHaveBeenLastCalledWith(false)
  })

  it('does not turn for a place that is busy without a click', async () => {
    const show = vi.fn()
    const turn = refreshTurn(show)
    turn.setBusy(true)
    turn.setBusy(false)
    await vi.advanceTimersByTimeAsync(LEAST_MS)
    expect(show).not.toHaveBeenCalled()
  })

  it('does nothing on a click while it turns, and reads again on one after', async () => {
    const refresh = vi.fn()
    const turn = refreshTurn(vi.fn())
    turn.click(refresh)
    turn.click(refresh)
    expect(refresh).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(LEAST_MS)
    turn.click(refresh)
    expect(refresh).toHaveBeenCalledTimes(2)
  })

  it('says nothing more once the button is gone', async () => {
    const show = vi.fn()
    const turn = refreshTurn(show)
    turn.click(() => undefined)
    turn.stop()
    await vi.advanceTimersByTimeAsync(LEAST_MS)
    expect(show.mock.calls).toEqual([[true]])
    expect(vi.getTimerCount()).toBe(0)
  })
})
