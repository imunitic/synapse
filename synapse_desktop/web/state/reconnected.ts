// What runs again when the connection to the host is made. The host greets every new connection
// with a hello: each hello after the first is a reconnect, after which what was read while the
// connection was down is read again. A read that failed is read again on any hello, the first
// included, for the first connection can be refused before it is greeted.

import { useEffect, useRef } from 'react'
import type { Capabilities } from '../../shared/protocol.ts'
import { bus } from '../transport/index.ts'

export interface Greeted {
  onHello(handler: (capabilities: Capabilities) => void): () => void
}

// Calls `action` on every hello, saying whether it is a reconnect: every hello but the first. A bus
// that has been greeted already calls a new handler at once with that hello, which is the
// connection in place and so not a reconnect either.
export function onConnected(greeted: Greeted, action: (reconnect: boolean) => void): () => void {
  let first = true
  return greeted.onHello(() => {
    const reconnect = !first
    first = false
    action(reconnect)
  })
}

// Runs `action`, as it is at the time, on each hello of the page's bus.
export function useConnected(action: (reconnect: boolean) => void): void {
  const latest = useRef(action)
  useEffect(() => {
    latest.current = action
  })
  useEffect(() => onConnected(bus(), (reconnect) => latest.current(reconnect)), [])
}
