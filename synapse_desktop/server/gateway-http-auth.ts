// Private gateway HTTP auth endpoints. This file never starts a public listener.
// The operator MUST provide a secure, externally configured credentials verifier.
// Do not mount these handlers on the existing localhost Node or Tauri hosts.
//
// The contract. Every answer is JSON with `Cache-Control: no-store` and `nosniff`. Every route
// first needs the exact public Host, and the exact public Origin (a GET may leave Origin out),
// else 403 `forbidden`. A method a route does not take gets 405 `method_not_allowed` with `Allow`.
// An unexpected failure gets 503 `service_unavailable`.
//
// POST /auth/session   Sign in. Body: application/json `{ username, password, remember? }`, at
//                      most 4096 bytes, read within `loginBodyTimeoutMs` (default 10 s).
//   200 `{ authenticated: true }` and the session cookie, its Max-Age the login's lifetime.
//   400 `invalid_request`: JSON that is not that object, or fields out of bounds (username 1-128,
//       password 1-1024 characters, remember a boolean).
//   413 `payload_too_large`: a declared or streamed body over 4096 bytes; 415
//       `unsupported_media_type`: another content type. Neither body is read to its end, so both
//       answers close the connection. A body past the deadline ends it without an answer.
//   401 `invalid_credentials`.
//   429 `too_many_attempts` with `retryAfterSeconds` and `Retry-After`: more than `maxAttempts`
//       (default 5) per peer in `attemptWindowMs` (default 60 s), every attempt counted, or the
//       aggregate bound of 30. Checked before the body is read; the verifier is not run. The aggregate
//       bound refusing is logged at most once a minute, with no address or name.
//   503 `service_unavailable`: no trusted client address (logged, at most once a minute);
//       `service_busy`: the password verifier is at its limit.
// POST /auth/activity  The app reports real use. 200 `{ authenticated: true }` and a renewed
//                      cookie; 401 `{ authenticated: false }` for no login or an ended one, which
//                      is never revived.
// POST /auth/logout    Ends the login of the cookie, if any, and its live connections. Always 200
//                      `{ authenticated: false }` with a cleared cookie, signed in or not, so that
//                      signing out twice is not an error.
// GET  /auth/me        200 `{ authenticated: true, userId }` while signed in, else 401
//                      `{ authenticated: false }`: a question about the login, so its absence is
//                      the answer 401, where logout reports an outcome and is 200 either way.
import type { IncomingMessage, Server, ServerResponse } from 'node:http'
import type { GatewaySession } from './gateway.ts'
import { createLoginLimiter, MAX_AGGREGATE_ATTEMPTS } from './gateway-login-limiter.ts'
import { VERIFIER_BUSY } from './gateway-password-verifier.ts'
import {
  clearSessionCookie,
  createGatewaySessions,
  type IssuedSession,
  sessionCookie,
  sessionTokenFromCookie,
} from './gateway-sessions.ts'

type SessionStore = ReturnType<typeof createGatewaySessions>

export const AUTH_PATHS = ['/auth/session', '/auth/logout', '/auth/me', '/auth/activity']

// The cookie lives exactly as long as the server accepts the login.
function cookieFor(issued: IssuedSession): string {
  return sessionCookie(issued.token, Math.ceil(issued.remainingMs / 1000))
}

export interface GatewayHttpAuthOptions {
  readonly publicHost: string
  readonly publicOrigin: string
  readonly sessions: SessionStore
  readonly onLogout?: (session: GatewaySession) => void
  // Return a trusted, fixed user ID or null. Never trust the submitted username
  // as an authenticated identity without checking its credential.
  readonly verifyCredentials: (
    username: string,
    password: string,
  ) => Promise<string | null | typeof VERIFIER_BUSY>
  // The configured reverse proxy must validate and replace forwarding headers.
  // Never select a key directly from an arbitrary client-supplied header.
  readonly peerKey?: (request: IncomingMessage) => string | null
  readonly maxAttempts?: number
  readonly attemptWindowMs?: number
  readonly maxTrackedPeers?: number
  // Optional finite read deadline, primarily useful for deterministic tests.
  readonly loginBodyTimeoutMs?: number
}

function respond(
  response: ServerResponse,
  status: number,
  body: object,
  headers: Readonly<Record<string, string>> = {},
): void {
  const payload = JSON.stringify(body)
  response.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(payload),
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...headers,
  })
  response.end(payload)
}

// The largest sign-in body read.
const MAX_LOGIN_BODY_BYTES = 4096

type Credentials = { username: string; password: string; remember: boolean }

// What reading a sign-in body came to: the credentials, or why there are none. `gone` is a body
// cut off, or not done by the deadline, after which the connection is ended without an answer.
type CredentialsRead =
  | { kind: 'credentials'; credentials: Credentials }
  | { kind: 'unsupported_media_type' }
  | { kind: 'too_large' }
  | { kind: 'invalid' }
  | { kind: 'gone' }

// The body, or `too_large` as soon as it passes the limit (the rest is left unread), or `gone`.
function readBody(
  request: IncomingMessage,
  timeoutMs: number,
): Promise<Buffer | 'too_large' | 'gone'> {
  return new Promise((resolve) => {
    const chunks: Buffer[] = []
    let size = 0
    let done = false
    const finish = (value: Buffer | 'too_large' | 'gone') => {
      if (done) return
      done = true
      clearTimeout(deadline)
      request.off('data', onData)
      resolve(value)
    }
    // Total read deadline, not merely an idle-socket timeout. Closing a slow
    // request releases the parser; no login verification runs on a partial body.
    const deadline = setTimeout(() => {
      finish('gone')
      request.destroy()
    }, timeoutMs)
    deadline.unref()
    const onData = (part: Buffer | string) => {
      const chunk = Buffer.isBuffer(part) ? part : Buffer.from(part)
      size += chunk.length
      if (size > MAX_LOGIN_BODY_BYTES) {
        request.pause()
        finish('too_large')
        return
      }
      chunks.push(chunk)
    }
    request.on('data', onData)
    request.once('end', () => finish(Buffer.concat(chunks)))
    request.once('error', () => finish('gone'))
    request.once('close', () => finish('gone'))
  })
}

async function readCredentials(
  request: IncomingMessage,
  timeoutMs: number,
): Promise<CredentialsRead> {
  if (request.headers['content-type']?.split(';')[0]?.trim().toLowerCase() !== 'application/json')
    return { kind: 'unsupported_media_type' }
  // A declared length over the limit is refused before anything is read.
  const declared = Number(request.headers['content-length'])
  if (Number.isFinite(declared) && declared > MAX_LOGIN_BODY_BYTES) return { kind: 'too_large' }
  const body = await readBody(request, timeoutMs)
  if (body === 'too_large' || body === 'gone') return { kind: body }
  try {
    const value: unknown = JSON.parse(body.toString('utf8'))
    if (value === null || typeof value !== 'object' || Array.isArray(value))
      return { kind: 'invalid' }
    const fields = value as Record<string, unknown>
    if (
      typeof fields.username !== 'string' ||
      typeof fields.password !== 'string' ||
      fields.username.length < 1 ||
      fields.username.length > 128 ||
      fields.password.length < 1 ||
      fields.password.length > 1024 ||
      (fields.remember !== undefined && typeof fields.remember !== 'boolean')
    )
      return { kind: 'invalid' }
    return {
      kind: 'credentials',
      credentials: {
        username: fields.username,
        password: fields.password,
        remember: fields.remember === true,
      },
    }
  } catch {
    return { kind: 'invalid' }
  }
}

export function createGatewayHttpAuthHandler(options: GatewayHttpAuthOptions) {
  let lastPeerWarningAt = Number.NEGATIVE_INFINITY
  let lastAggregateWarningAt = Number.NEGATIVE_INFINITY
  const readTimeoutMs = options.loginBodyTimeoutMs ?? 10_000
  if (!Number.isSafeInteger(readTimeoutMs) || readTimeoutMs < 1 || readTimeoutMs > 60_000) {
    throw new Error('invalid login body deadline')
  }
  const limiter = createLoginLimiter({
    maxAttempts: options.maxAttempts ?? 5,
    windowMs: options.attemptWindowMs ?? 60_000,
    maxPeers: options.maxTrackedPeers ?? 1024,
  })
  return (request: IncomingMessage, response: ServerResponse) => {
    if (!AUTH_PATHS.includes(request.url ?? '')) return

    if (
      request.headers.host !== options.publicHost ||
      (request.method !== 'GET' && request.headers.origin !== options.publicOrigin) ||
      (request.method === 'GET' &&
        request.headers.origin !== undefined &&
        request.headers.origin !== options.publicOrigin)
    ) {
      respond(response, 403, { error: 'forbidden' })
      return
    }

    void (async () => {
      try {
        if (request.url === '/auth/session') {
          if (request.method !== 'POST') {
            respond(response, 405, { error: 'method_not_allowed' }, { Allow: 'POST' })
            return
          }
          const peer = options.peerKey ? options.peerKey(request) : request.socket.remoteAddress
          if (!peer) {
            // Do not echo the malformed forwarded header or other request
            // secrets into logs. A missing trusted client identity is an
            // operator/proxy failure, not a rate-limit violation.
            const time = Date.now()
            if (time - lastPeerWarningAt >= 60_000) {
              lastPeerWarningAt = time
              console.error('Synapse gateway: missing or invalid trusted client address')
            }
            respond(response, 503, { error: 'service_unavailable' })
            return
          }
          if (!limiter.allow(peer)) {
            // The aggregate bound refusing means attempts from many addresses; it refuses real
            // sign-ins too. Logged at most once a minute, without any address or name.
            if (limiter.aggregateFull()) {
              const time = Date.now()
              if (time - lastAggregateWarningAt >= 60_000) {
                lastAggregateWarningAt = time
                console.error(
                  `Synapse gateway: sign-in attempts from all addresses reached ${MAX_AGGREGATE_ATTEMPTS} in a window (${limiter.trackedPeers()} addresses); sign-ins are refused until it passes`,
                )
              }
            }
            // Whole seconds, rounded up, so that a client that waits that long is admitted.
            const seconds = Math.max(1, Math.ceil(limiter.retryAfterMs(peer) / 1000))
            respond(
              response,
              429,
              { error: 'too_many_attempts', retryAfterSeconds: seconds },
              { 'Retry-After': String(seconds) },
            )
            return
          }
          const read = await readCredentials(request, readTimeoutMs)
          if (read.kind === 'gone') return
          if (read.kind !== 'credentials') {
            if (response.destroyed) return
            const [status, error] =
              read.kind === 'too_large'
                ? [413, 'payload_too_large']
                : read.kind === 'unsupported_media_type'
                  ? [415, 'unsupported_media_type']
                  : [400, 'invalid_request']
            // A body that is not read to its end is not read at all: the connection closes after
            // the answer instead of waiting for the rest.
            const unread = read.kind !== 'invalid'
            respond(response, status, { error }, unread ? { Connection: 'close' } : {})
            if (unread) response.once('finish', () => request.destroy())
            return
          }
          const { credentials } = read
          // A verifier must establish identity independently of the browser.
          const userId = await options.verifyCredentials(credentials.username, credentials.password)
          if (userId === VERIFIER_BUSY) {
            respond(response, 503, { error: 'service_busy' })
            return
          }
          if (!userId) {
            respond(response, 401, { error: 'invalid_credentials' })
            return
          }
          const issued = options.sessions.issue(userId, credentials.remember)
          respond(response, 200, { authenticated: true }, { 'Set-Cookie': cookieFor(issued) })
          return
        }
        if (request.url === '/auth/activity') {
          if (request.method !== 'POST') {
            respond(response, 405, { error: 'method_not_allowed' }, { Allow: 'POST' })
            return
          }
          // Real use reported by the app extends the login and renews its
          // cookie. An ended login is never revived.
          const token = sessionTokenFromCookie(request.headers.cookie)
          const touched = token === null ? null : options.sessions.touch(token)
          if (touched === null) {
            respond(response, 401, { authenticated: false })
            return
          }
          respond(response, 200, { authenticated: true }, { 'Set-Cookie': cookieFor(touched) })
          return
        }
        if (request.url === '/auth/logout') {
          if (request.method !== 'POST') {
            respond(response, 405, { error: 'method_not_allowed' }, { Allow: 'POST' })
            return
          }
          const token = sessionTokenFromCookie(request.headers.cookie)
          const session = await options.sessions.authenticate(request)
          if (token !== null) options.sessions.revoke(token)
          try {
            if (session !== null) options.onLogout?.(session)
          } catch {
            console.error('Synapse gateway: logout connection cleanup failed')
          }
          respond(response, 200, { authenticated: false }, { 'Set-Cookie': clearSessionCookie() })
          return
        }
        if (request.method !== 'GET') {
          respond(response, 405, { error: 'method_not_allowed' }, { Allow: 'GET' })
          return
        }
        const session = await options.sessions.authenticate(request)
        respond(
          response,
          session === null ? 401 : 200,
          session === null
            ? { authenticated: false }
            : { authenticated: true, userId: session.userId },
        )
      } catch {
        if (!response.headersSent && !response.destroyed) {
          respond(response, 503, { error: 'service_unavailable' })
        }
      }
    })()
  }
}

export function attachGatewayHttpAuth(server: Server, options: GatewayHttpAuthOptions): void {
  server.on('request', createGatewayHttpAuthHandler(options))
}
