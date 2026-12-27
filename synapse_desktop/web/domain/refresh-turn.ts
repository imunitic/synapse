// The rule for how long the icon of a refresh button turns: from a click until the reading the click
// started is over and the place is not busy, and at least LEAST_MS, because most reads are too quick
// to be seen.
export const LEAST_MS = 600

// The turning of one refresh button.
export interface RefreshTurn {
  click(refresh: () => void | Promise<unknown>): void
  setBusy(busy: boolean): void
  // The button is gone: nothing is to turn or to end any more.
  stop(): void
}

// `show` is told when the turning starts and when it ends.
export function refreshTurn(show: (turning: boolean) => void): RefreshTurn {
  let turning = false
  let reading = false
  let early = false
  let busy = false
  let timer: ReturnType<typeof setTimeout> | undefined

  function endWhenOver() {
    if (!turning || reading || early || busy) return
    turning = false
    show(false)
  }

  return {
    click(refresh) {
      if (turning) return
      const result = refresh()
      turning = true
      reading = true
      early = true
      show(true)
      timer = setTimeout(() => {
        early = false
        endWhenOver()
      }, LEAST_MS)
      const over = () => {
        reading = false
        endWhenOver()
      }
      // The place itself shows why a reading failed.
      void Promise.resolve(result).then(over, over)
    },
    setBusy(next) {
      busy = next
      endWhenOver()
    },
    stop() {
      clearTimeout(timer)
    },
  }
}
