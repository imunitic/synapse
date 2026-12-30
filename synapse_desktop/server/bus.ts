// The Node host of the bus: a WebSocket on BUS_PATH is one connection, which says what this host can
// do and answers the messages of the frontend by the handlers below.

import type { IncomingMessage, Server } from 'node:http'
import { WebSocketServer, type WebSocket } from 'ws'
import { BUS_PATH, TOKEN_HEADER } from '../shared/constants.ts'
import { serve, type Connection } from '../shared/dispatch.ts'
import type { HostLink } from '../shared/link.ts'
import { type Capabilities } from '../shared/protocol.ts'
import { hostHandlers, type Context } from './calls.ts'
import { createTopics } from './topics.ts'
import { terminalHandlers, terminalStream } from './terminal-bus.ts'
import type { Sessions, Sink } from './terminal-sessions.ts'
import { checkUpgrade, type Policy } from './guards.ts'

// The one user this host serves, to whom a session belongs.
export const LOCAL_USER = 'local'

export const nodeCapabilities: Capabilities = {
  host: 'node',
  shell: true,
  installActions: true,
  transcriptPages: true,
}

// The largest message the private gateway relays (its upstream maxPayload); one larger ends the
// whole connection of the page, every terminal and subscription with it.
export const GATEWAY_MAX_MESSAGE_BYTES = 1024 * 1024

// A WebSocket as the host's end of a Link: JSON in each direction. With `maxMessageBytes`, a reply
// that would be larger is answered with the error too_large instead, so that only that call fails;
// any other message that large is left out and reported.
export function socketLink(
  ws: WebSocket,
  limits: { maxMessageBytes?: number; report?: (error: unknown) => void } = {},
): HostLink {
  return {
    send(message) {
      if (ws.readyState !== ws.OPEN) return
      let text = JSON.stringify(message)
      const max = limits.maxMessageBytes
      if (max !== undefined && text.length > max / 3 && Buffer.byteLength(text) > max) {
        if (message.kind !== 'reply') {
          limits.report?.(new Error(`a  message over  bytes was not sent`))
          return
        }
        text = JSON.stringify({
          kind: 'reply',
          id: message.id,
          error: { code: 'too_large', message: 'the answer is too large to send to this page' },
        })
      }
      ws.send(text)
    },
    onMessage(handler) {
      const listener = (data: unknown) => {
        let parsed: unknown
        try {
          parsed = JSON.parse(String(data))
        } catch {
          return
        }
        handler(parsed as never)
      }
      ws.on('message', listener)
      return () => ws.off('message', listener)
    },
    onClose(handler) {
      ws.on('close', handler)
      return () => ws.off('close', handler)
    },
    close() {
      ws.close()
    },
  }
}

function header(req: IncomingMessage, name: string): string | undefined {
  const value = req.headers[name]
  return Array.isArray(value) ? value[0] : value
}

// What a host needs to serve the bus to its clients.
export interface BusDeps {
  policy: Policy
  context: Context
  sessions: Sessions
  capabilities?: Capabilities
  report?: (error: unknown) => void
  // Behind the private gateway: GATEWAY_MAX_MESSAGE_BYTES. Unset for localhost, which has no limit.
  maxMessageBytes?: number
}

// Answers the WebSocket handshakes on BUS_PATH. Host, Origin and the token are checked once, at
// connect; a connection that passed is the page's own.
export function attachBus(server: Server, deps: BusDeps): void {
  const sockets = new WebSocketServer({ noServer: true, maxPayload: 1024 * 1024 })
  const subscribe = createTopics({ context: deps.context, sessions: deps.sessions })
  server.on('upgrade', (req, socket, head) => {
    if (req.url !== BUS_PATH) return
    const refusal = checkUpgrade(
      {
        host: header(req, 'host'),
        origin: header(req, 'origin'),
        token: header(req, TOKEN_HEADER),
      },
      deps.policy,
    )
    if (refusal !== null) {
      socket.write(`HTTP/1.1 ${refusal.status} Refused\r\nConnection: close\r\n\r\n`)
      socket.destroy()
      return
    }
    sockets.handleUpgrade(req, socket, head, (ws) => {
      const link = socketLink(ws, {
        ...(deps.maxMessageBytes === undefined ? {} : { maxMessageBytes: deps.maxMessageBytes }),
        report: deps.report ?? ((error) => console.error(error)),
      })
      let connection: Connection | null = null
      // What a session prints goes to this connection's stream of it.
      const sink: Sink = { send: (session, message) => connection?.stream(session, message) }
      connection = serve(link, {
        handlers: {
          ...hostHandlers(deps.context),
          ...terminalHandlers(deps.sessions, LOCAL_USER, sink),
        },
        subscribe,
        onStream: terminalStream(deps.sessions, LOCAL_USER, sink),
        capabilities: deps.capabilities ?? nodeCapabilities,
        report: deps.report ?? ((error) => console.error(error)),
      })
      // A connection that goes leaves its sessions running.
      link.onClose(() => deps.sessions.detachAll(sink))
    })
  })
}
