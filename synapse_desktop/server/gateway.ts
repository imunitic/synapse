// The remote PWA gateway transports Synapse's existing /api/bus WebSocket.
// It intentionally does not start a listener or create login sessions: its caller
// must supply a trusted server-side session lookup and operator-owned host map.
// The old localhost Node host and Tauri IPC are unaffected.
//
// What an upgrade request is answered:
//   any path but BUS_PATH: dropped without an answer (another upgrade listener may own it).
//   403: Host or Origin is not the public one, or the user has no private host.
//   401: no valid login, or one that was revoked or expired.
//   503: the session store failed while checking the login.
//   502: the backend address is unusable, or the backend refused or did not finish its handshake
//        within upstreamHandshakeMs.
//   429 with Retry-After: the account is at its connection limit and the close below could not
//        be sent.
//   101: relayed to the user's backend until either side ends.
// Close codes on an upgraded connection:
//   CLOSE_REPLACED (4001): at the limit, a newer connection of the same login took this one's place.
//   CLOSE_TOO_MANY (4029): the account is at its connection limit (maxConnectionsPerUser, default
//        8); nothing was relayed.
//   Otherwise the connection is cut when the login stops being valid (checked every recheckMs),
//   when the heartbeat or flow control gives up, or when the backend goes.
import type { IncomingMessage, Server } from 'node:http'
import type { Duplex } from 'node:stream'
import { WebSocket, WebSocketServer } from 'ws'
import { BUS_PATH, CLOSE_REPLACED, CLOSE_TOO_MANY, TOKEN_HEADER } from '../shared/constants.ts'
import { hostForPrincipal, RouteDenied, type PrivateHost } from './gateway-routing.ts'
import {
  attachGatewayFlow,
  validateGatewayFlowOptions,
  type GatewayFlowOptions,
} from './gateway-flow-control.ts'
import { attachGatewayHeartbeat, validateGatewayHeartbeat } from './gateway-heartbeat.ts'

export interface GatewaySession {
  readonly userId: string
  readonly sessionId: string
}

export interface GatewayHost extends PrivateHost {
  // Private, per-container handshake credential; never accept this from the browser.
  readonly backendToken: string
  readonly backendOrigin: string
}

export interface GatewayOptions {
  readonly publicHost: string
  readonly publicOrigin: string
  readonly hosts: ReadonlyMap<string, GatewayHost>
  // Must check an authenticated server-side session record, never a client user header.
  readonly authenticate: (request: IncomingMessage) => Promise<GatewaySession | null>
  // Must re-check revocation and expiry, not merely whether an ID still exists.
  readonly sessionValid: (session: GatewaySession) => Promise<boolean>
  readonly recheckMs?: number
  readonly maxConnectionsPerUser?: number
  readonly heartbeatMs?: number
  // How long the backend may take to answer the WebSocket handshake; 5 s by default.
  readonly upstreamHandshakeMs?: number
  readonly flowOptions?: GatewayFlowOptions
}

// The statuses a refused upgrade can get, with their reason phrases.
const REFUSAL_REASONS = {
  401: 'Unauthorized',
  403: 'Forbidden',
  429: 'Too Many Requests',
  502: 'Bad Gateway',
  503: 'Service Unavailable',
} as const

type RefusalStatus = keyof typeof REFUSAL_REASONS

// A 429 here means all of the user's connection slots are taken and the WebSocket close with
// CLOSE_TOO_MANY could not be sent. A slot frees when a tab closes or its heartbeat fails, so a
// few seconds is the wait before one is likely free again; the browser's own reconnect backoff
// decides the actual retry.
const CONNECTION_LIMIT_RETRY_SECONDS = 5

// Open connections per account by default: a laptop and a phone with a few tabs each.
export const DEFAULT_MAX_CONNECTIONS_PER_USER = 8

// How long a connection closed with a code has to finish the closing handshake before it is cut.
const CLOSE_GRACE_MS = 1000

// Ends a browser connection with a close code its page can read, then cuts it if the browser
// does not answer in time. Until then ws still reads what the browser sends, and a bad frame
// makes it emit 'error', which would end the gateway process if nothing listened.
function closeWith(client: WebSocket, code: number, reason: string): void {
  client.on('error', () => client.terminate())
  client.close(code, reason)
  setTimeout(() => client.terminate(), CLOSE_GRACE_MS).unref()
}

function refusal(socket: Duplex, status: RefusalStatus): void {
  if (socket.destroyed) return
  const reason = REFUSAL_REASONS[status]
  const retryAfter = status === 429 ? `Retry-After: ${CONNECTION_LIMIT_RETRY_SECONDS}\r\n` : ''
  socket.end(
    `HTTP/1.1 ${status} ${reason}\r\nConnection: close\r\n${retryAfter}Content-Length: 0\r\n\r\n`,
  )
}

// A second line only: the config check (`validateConfig` in private-gateway-config.ts) is the
// authority on which backends are allowed, loopback or RFC1918 IPv4, and refuses startup
// otherwise. This rechecks the shape of the URL before any connection is made.
function targetUrl(host: GatewayHost): string {
  const url = new URL(host.backend)
  if (
    !['http:', 'https:', 'ws:', 'wss:'].includes(url.protocol) ||
    url.username ||
    url.password ||
    (url.pathname !== '/' && url.pathname !== '') ||
    url.search ||
    url.hash ||
    !host.backendToken ||
    !host.backendOrigin
  ) {
    throw new RouteDenied()
  }
  url.protocol = url.protocol === 'https:' || url.protocol === 'wss:' ? 'wss:' : 'ws:'
  url.pathname = BUS_PATH
  return url.href
}

const MAX_FRAME = 1024 * 1024

// The browser side is compressed: the bus carries JSON (transcripts, terminal output, files, diffs)
// to phones and remote laptops, and the ingress proxy cannot compress WebSocket frames. Small
// messages go as they are, and zlib's memory is bounded for the 256 MB, half-CPU gateway with a
// few connections per account. maxPayload still bounds the decompressed size. The private link to
// the backend stays uncompressed, where compression would only cost CPU.
const BROWSER_DEFLATE = {
  threshold: 1024,
  serverMaxWindowBits: 13,
  zlibDeflateOptions: { memLevel: 7, level: 6 },
} as const

// The caller serves the PWA over authenticated HTTPS on this same server and
// must attach this handler only to its *private* application gateway.
export function attachGateway(server: Server, options: GatewayOptions) {
  validateGatewayFlowOptions(options.flowOptions)
  validateGatewayHeartbeat(options.heartbeatMs)
  const upstreamHandshakeMs = options.upstreamHandshakeMs ?? 5000
  if (!Number.isInteger(upstreamHandshakeMs) || upstreamHandshakeMs < 1) {
    throw new Error('invalid upstream handshake timeout')
  }
  const sockets = new WebSocketServer({
    noServer: true,
    maxPayload: MAX_FRAME,
    perMessageDeflate: BROWSER_DEFLATE,
  })
  const interval = options.recheckMs ?? 15_000
  const maxConnectionsPerUser = options.maxConnectionsPerUser ?? DEFAULT_MAX_CONNECTIONS_PER_USER
  // `replace` ends a connection whose place a newer one of the same login takes; `terminate`
  // ends it for any other reason.
  const activeByUser = new Map<
    string,
    Set<{ sessionId: string; terminate: () => void; replace: () => void }>
  >()
  // The Node host currently owns terminals as one local user. Sharing its
  // backend across gateway accounts would therefore share their terminal
  // namespace. Reject even an accidental duplicate private host mapping.
  const routedBackends = new Set<string>()
  for (const [userId, host] of options.hosts) {
    if (userId !== host.userId) {
      throw new Error('gateway host mapping user does not match its account')
    }
    const target = targetUrl(host)
    if (routedBackends.has(target)) {
      throw new Error('gateway accounts must not share a private backend')
    }
    routedBackends.add(target)
  }
  if (!Number.isSafeInteger(maxConnectionsPerUser) || maxConnectionsPerUser < 1) {
    throw new Error('invalid per-user connection limit')
  }
  if (!Number.isFinite(interval) || interval < 10) {
    throw new Error('invalid session check interval')
  }

  server.on('upgrade', (req, socket, head) => {
    socket.on('error', () => socket.destroy())
    let abort: () => void = () => socket.destroy()
    if (req.url !== BUS_PATH) {
      socket.destroy()
      return
    }
    // Browsers send Origin for WebSocket; neither Origin nor Host is user identity.
    if (req.headers.host !== options.publicHost || req.headers.origin !== options.publicOrigin) {
      refusal(socket, 403)
      return
    }

    void (async () => {
      let session: GatewaySession | null
      try {
        session = await options.authenticate(req)
      } catch {
        refusal(socket, 401)
        return
      }
      if (session === null || !session.sessionId || !session.userId) {
        refusal(socket, 401)
        return
      }

      const verifiedSession = session
      let host: GatewayHost
      try {
        host = hostForPrincipal(session, options.hosts)
      } catch {
        refusal(socket, 403)
        return
      }
      // A check that fails is the session store's failure, not a refusal of the account.
      let valid: boolean
      try {
        valid = await options.sessionValid(verifiedSession)
      } catch {
        refusal(socket, 503)
        return
      }
      if (!valid) {
        refusal(socket, 401)
        return
      }

      let target: string
      try {
        target = targetUrl(host)
      } catch {
        refusal(socket, 502)
        return
      }
      if (socket.destroyed) return
      let userConnections = activeByUser.get(verifiedSession.userId)
      if (!userConnections) {
        userConnections = new Set()
        activeByUser.set(verifiedSession.userId, userConnections)
      }
      if (userConnections.size >= maxConnectionsPerUser) {
        // An identical server-issued session reconnect is allowed to replace
        // one of its own older sockets. Never displace another login session.
        const previous = [...userConnections].find(
          (entry) => entry.sessionId === verifiedSession.sessionId,
        )
        if (!previous) {
          // Upgrade only to say why, so the page can tell the person; nothing is relayed.
          try {
            sockets.handleUpgrade(req, socket, head, (client) => {
              closeWith(client, CLOSE_TOO_MANY, 'too many connections')
            })
          } catch {
            refusal(socket, 429)
          }
          return
        }
        previous.replace()
        // Terminating a single-slot user removes their empty tracking set.
        activeByUser.set(verifiedSession.userId, userConnections)
      }
      const connections = userConnections
      let released = false
      const release = () => {
        if (released) return
        released = true
        connections.delete(tracked)
        if (connections.size === 0) activeByUser.delete(verifiedSession.userId)
      }
      const tracked = {
        sessionId: verifiedSession.sessionId,
        terminate: () => {
          release()
          socket.destroy()
        },
        replace: () => tracked.terminate(),
      }
      connections.add(tracked)
      abort = () => tracked.terminate()

      // Only gateway-generated headers travel to the backend. Browser cookies,
      // Authorization, Host, user IDs and chosen target URLs are never forwarded.
      let upstream: WebSocket
      try {
        upstream = new WebSocket(target, {
          origin: host.backendOrigin,
          headers: { [TOKEN_HEADER]: host.backendToken },
          handshakeTimeout: upstreamHandshakeMs,
          maxPayload: MAX_FRAME,
          perMessageDeflate: false,
        })
      } catch {
        release()
        refusal(socket, 502)
        return
      }
      tracked.terminate = () => {
        release()
        socket.destroy()
        upstream.terminate()
      }
      let completed = false
      const fail = () => {
        if (completed) return
        completed = true
        release()
        upstream.terminate()
        refusal(socket, 502)
      }
      const onSocketClose = () => {
        release()
        upstream.terminate()
      }
      socket.once('close', onSocketClose)
      upstream.once('error', fail)
      upstream.once('close', fail)
      upstream.once('open', () => {
        if (completed || socket.destroyed) {
          release()
          upstream.terminate()
          return
        }
        completed = true
        try {
          sockets.handleUpgrade(req, socket, head, (client) => {
            socket.off('close', onSocketClose)
            upstream.off('error', fail)
            upstream.off('close', fail)
            let stopSessionCheck = () => {}
            let closing = false
            let validating = false
            let stopFlow = () => {}
            let stopHeartbeat = () => {}
            // With a code, the browser is told why before the connection ends.
            const shut = (code?: number) => {
              if (closing) return
              closing = true
              stopSessionCheck()
              stopFlow()
              stopHeartbeat()
              release()
              if (code === undefined) client.terminate()
              else closeWith(client, code, 'replaced by a newer connection')
              upstream.terminate()
            }
            tracked.terminate = () => shut()
            tracked.replace = () => shut(CLOSE_REPLACED)
            const end = () => shut()
            client.on('close', end)
            upstream.on('close', end)
            client.on('error', end)
            upstream.on('error', end)
            try {
              stopFlow = attachGatewayFlow(client, upstream, end, options.flowOptions)
              stopHeartbeat = attachGatewayHeartbeat(client, upstream, end, options.heartbeatMs)
            } catch {
              shut()
              return
            }
            const timer = setInterval(() => {
              if (closing) return
              if (validating) return
              validating = true
              void options
                .sessionValid(verifiedSession)
                .then((valid) => {
                  if (!valid) shut()
                })
                .catch(end)
                .finally(() => {
                  validating = false
                })
            }, interval)
            stopSessionCheck = () => clearInterval(timer)
            timer.unref()
          })
        } catch {
          abort()
        }
      })
    })().catch(() => {
      abort()
    })
  })
  const disconnect = (session: GatewaySession) => {
    const connections = activeByUser.get(session.userId)
    for (const entry of connections ?? []) {
      if (entry.sessionId === session.sessionId) entry.terminate()
    }
  }
  // Ends every relayed and pending connection, as a shutdown does; browsers
  // see the socket close and reconnect once the gateway is back.
  const disconnectAll = () => {
    for (const connections of [...activeByUser.values()]) {
      for (const entry of [...connections]) entry.terminate()
    }
  }
  return Object.assign(disconnect, { disconnectAll })
}
