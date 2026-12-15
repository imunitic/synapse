import { describe, expect, it } from 'vitest'
import type { Capabilities } from '../../shared/protocol.ts'
import { onConnected, type Greeted } from './reconnected.ts'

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

describe('onConnected', () => {
  it('runs for the connection in place, and tells each reconnect after it apart', () => {
    const { bus, hello } = fakeBus(true)
    const seen: boolean[] = []
    onConnected(bus, (reconnect) => seen.push(reconnect))
    hello()
    hello()
    expect(seen).toEqual([false, true, true])
  })

  // A first connection refused before its hello leaves a failed read: the first hello that comes
  // is the one that can read it again.
  it('runs on the first hello of a bus not greeted yet, which is no reconnect', () => {
    const { bus, hello } = fakeBus(false)
    const seen: boolean[] = []
    onConnected(bus, (reconnect) => seen.push(reconnect))
    expect(seen).toEqual([])
    hello()
    hello()
    expect(seen).toEqual([false, true])
  })

  it('stops when unsubscribed', () => {
    const { bus, hello } = fakeBus(true)
    const seen: boolean[] = []
    const stop = onConnected(bus, (reconnect) => seen.push(reconnect))
    stop()
    hello()
    expect(seen).toEqual([false])
  })
})
