// What runs again when the connection to the host comes back. The host greets every new
// connection with a hello, so each hello after the first is a reconnect: what was read while
// the connection was down, or failed for that reason, is read again.

import { useEffect, useRef } from 'react'
import type { Capabilities } from '../../shared/protocol.ts'
import { bus } from '../transport/index.ts'

export interface Greeted {
  onHello(handler: (capabilities: Capabilities) => void): () => void
}

// Calls `action` on every hello but the first. A bus that has been greeted already calls a new
// handler at once with that hello, which is the connection in place, so it is skipped too.
export function onReconnected(greeted: Greeted, action: () => void): () => void {
  let first = true
  return greeted.onHello(() => {
    if (first) {
      first = false
      return
    }
    action()
  })
}

// Runs `action`, as it is at the time, each time the connection comes back.
export function useReconnected(action: () => void): void {
  const latest = useRef(action)
  useEffect(() => {
    latest.current = action
  })
  useEffect(() => onReconnected(bus(), () => latest.current()), [])
}
