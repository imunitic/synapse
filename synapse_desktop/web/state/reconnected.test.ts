import { describe, expect, it } from 'vitest'
import type { Capabilities } from '../../shared/protocol.ts'
import { onReconnected, type Greeted } from './reconnected.ts'

// A bus that remembers its last hello and passes it to a new handler at once, as Bus does.
function fakeBus(greeted: boolean) {
  const handlers = new Set<(capabilities: Capabilities) => void>()
  const capabilities = {} as Capabilities
  const bus: Greeted = {
    onHello(handler) {
      handlers.add(handler)
      if (greeted) handler(capabilities)
      return () => handlers.delete(handler)
    },
  }
  return {
    bus,
    hello() {
      greeted = true
      for (const handler of [...handlers]) handler(capabilities)
    },
  }
}

describe('onReconnected', () => {
  it('does not run for the connection in place, and runs on each reconnect', () => {
    const { bus, hello } = fakeBus(true)
    let runs = 0
    onReconnected(bus, () => (runs += 1))
    expect(runs).toBe(0)
    hello()
    hello()
    expect(runs).toBe(2)
  })

  it('does not run for the first connection when the bus has not been greeted yet', () => {
    const { bus, hello } = fakeBus(false)
    let runs = 0
    onReconnected(bus, () => (runs += 1))
    hello()
    expect(runs).toBe(0)
    hello()
    expect(runs).toBe(1)
  })

  it('stops when unsubscribed', () => {
    const { bus, hello } = fakeBus(true)
    let runs = 0
    const stop = onReconnected(bus, () => (runs += 1))
    stop()
    hello()
    expect(runs).toBe(0)
  })
})
