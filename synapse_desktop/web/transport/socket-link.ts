// The frontend's end of a Link over a WebSocket to the host's bus, which the dev server proxies to
// the host with the token added. What is sent before the socket has opened waits for it.

import { BUS_PATH } from '../../shared/constants.ts'
import { Bus } from '../../shared/bus.ts'
import type { ClientLink } from '../../shared/link.ts'
import { Reconnector } from './connection.ts'

// Opens the socket and makes a ClientLink of it.
// `onClosed` gets the close code, which tells a gateway's reasons apart.
export function socketLink(
  url: string,
  onOpen?: () => void,
  onClosed?: (code: number) => void,
): ClientLink {
  const socket = new WebSocket(url)
  if (onClosed) socket.addEventListener('close', (event) => onClosed(event.code))
  const waiting: string[] = []
  socket.addEventListener('open', () => {
    for (const text of waiting.splice(0)) socket.send(text)
    onOpen?.()
  })
  return {
    send(message) {
      const text = JSON.stringify(message)
      if (socket.readyState === WebSocket.OPEN) socket.send(text)
      else if (socket.readyState === WebSocket.CONNECTING) waiting.push(text)
    },
    onMessage(handler) {
      const listener = (event: MessageEvent<unknown>) => {
        if (typeof event.data !== 'string') return
        try {
          handler(JSON.parse(event.data) as never)
        } catch {
          // Not JSON: not a message.
        }
      }
      socket.addEventListener('message', listener)
      return () => socket.removeEventListener('message', listener)
    },
    onClose(handler) {
      socket.addEventListener('close', handler)
      return () => socket.removeEventListener('close', handler)
    },
    close() {
      socket.close()
    },
  }
}

let reconnector: Reconnector | null = null

// The connection of the page's bus, once connectBus has made it.
export function socketConnection(): Reconnector | null {
  return reconnector
}

// A bus on the page's own host, made again after the connection is lost.
// In a private session the Reconnector finds out why before it retries.
export function connectBus(): Bus {
  const scheme = location.protocol === 'https:' ? 'wss' : 'ws'
  const url = `${scheme}://${location.host}${BUS_PATH}`
  const bus = new Bus()
  reconnector = new Reconnector({
    connect: ({ opened, closed }) => {
      const link = socketLink(url, undefined, closed)
      // Connected once the host has spoken, not when the socket opens: the gateway opens a
      // socket only to close it with a reason when the account has too many connections, and
      // that must not reset the reconnect backoff.
      const stop = link.onMessage(() => {
        stop()
        opened()
      })
      bus.attach(link)
    },
    fetch: (input, init) => fetch(input, init),
    setTimeout: (run, ms) => window.setTimeout(run, ms),
    clearTimeout: (handle) => window.clearTimeout(handle as number),
  })
  reconnector.start()
  return bus
}
