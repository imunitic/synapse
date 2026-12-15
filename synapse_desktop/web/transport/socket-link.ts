// The frontend's end of a Link over a WebSocket to the host's bus, which the dev server proxies to
// the host with the token added. What is sent before the socket has opened waits for it.

import { BUS_PATH } from '../../shared/constants.ts'
import { Bus } from '../../shared/bus.ts'
import type { ClientLink } from '../../shared/link.ts'
import { Reconnector } from './connection.ts'

export function socketLink(url: string, onOpen?: () => void): ClientLink {
  const socket = new WebSocket(url)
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
      const link = socketLink(url, opened)
      link.onClose(closed)
      bus.attach(link)
    },
    fetch: (input, init) => fetch(input, init),
    setTimeout: (run, ms) => window.setTimeout(run, ms),
    clearTimeout: (handle) => window.clearTimeout(handle as number),
  })
  reconnector.start()
  return bus
}
