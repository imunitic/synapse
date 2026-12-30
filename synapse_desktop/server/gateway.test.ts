import { createServer, type Server } from 'node:http'
import { createConnection } from 'node:net'
import type { Duplex } from 'node:stream'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { WebSocket, WebSocketServer } from 'ws'
import { BUS_PATH, CLOSE_REPLACED, CLOSE_TOO_MANY, TOKEN_HEADER } from '../shared/constants.ts'
import { attachGateway, type GatewayHost, type GatewaySession } from './gateway.ts'
import { closeOf, nextEvent, until, within } from './gateway-test-waits.ts'

const ORIGIN = 'https://synapse.example.test'
const TOKEN_A = 'private-token-a'
const TOKEN_B = 'private-token-b'
// The gateway's intervals in these tests; every wait below is derived from them.
const RECHECK_MS = 20
const HEARTBEAT_MS = 80
const HANDSHAKE_MS = 100

let gateway: Server
let backendA: Server
let backendB: Server
let gatewayPort: number
let aCount: number
let bCount: number
let aHeaders: Record<string, string | string[] | undefined>
let bHeaders: Record<string, string | string[] | undefined>
let revoked: Set<string>
let refuseBackendA: boolean
let stallBackendA: boolean
let sessionStoreFails: boolean
// While set, the session check never answers; how many checks are waiting for an answer.
let sessionCheckHangs: boolean
let sessionChecksWaiting: number
let stalledSockets: Set<Duplex>
let clients: WebSocket[]
let upstreams: WebSocket[]
let disconnectAll: () => void

async function listen(server: Server): Promise<number> {
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (address === null || typeof address === 'string') throw new Error('no server port')
  return address.port
}

function privateBackend(
  name: string,
  token: string,
  increment: (headers: typeof aHeaders) => void,
): Server {
  const server = createServer((_req, res) => {
    res.writeHead(404).end()
  })
  const sockets = new WebSocketServer({ noServer: true })
  server.on('upgrade', (req, socket, head) => {
    if (name === 'a' && stallBackendA) {
      stalledSockets.add(socket)
      socket.once('close', () => stalledSockets.delete(socket))
      // An HTTP server keeps a socket half open: when the gateway gives up, close this side too.
      socket.once('end', () => socket.destroy())
      return
    }
    if (name === 'a' && refuseBackendA) {
      socket.end('HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\n\r\n')
      return
    }
    if (
      req.url !== BUS_PATH ||
      req.headers[TOKEN_HEADER] !== token ||
      req.headers.origin !== 'http://gateway.internal'
    ) {
      socket.write('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n')
      socket.destroy()
      return
    }
    increment(req.headers)
    sockets.handleUpgrade(req, socket, head, (ws) => {
      upstreams.push(ws)
      ws.send(JSON.stringify({ kind: 'hello', from: name }))
      ws.on('message', (data) => ws.send(data.toString()))
    })
  })
  return server
}

interface Connected {
  socket: WebSocket
  next: () => Promise<unknown>
}

function connect(
  cookie?: string,
  headers: Record<string, string> = {},
  origin = ORIGIN,
  autoPong = true,
): Promise<Connected | { refused: number; retryAfter?: string } | { closed: number }> {
  // Connected only once the backend's first message (its hello) came through: a connection over
  // the cap also opens, and is then closed with a code, which is what it resolves with.
  return new Promise((resolve) => {
    const socket = new WebSocket(`ws://127.0.0.1:${gatewayPort}${BUS_PATH}`, {
      origin,
      autoPong,
      headers: { ...(cookie ? { cookie } : {}), ...headers },
    })
    clients.push(socket)
    const queued: unknown[] = []
    const waiting: Array<(value: unknown) => void> = []
    socket.on('message', (data) => {
      const value: unknown = JSON.parse(String(data))
      const listener = waiting.shift()
      if (listener === undefined) queued.push(value)
      else listener(value)
      resolve({ socket, next })
    })
    const next = (): Promise<unknown> =>
      new Promise((done) => {
        const value = queued.shift()
        if (value === undefined) waiting.push(done)
        else done(value)
      })
    socket.once('close', (code) => resolve({ closed: code }))
    socket.once('unexpected-response', (_request, response) => {
      const refused = response.statusCode ?? 0
      resolve(
        refused === 429 ? { refused, retryAfter: response.headers['retry-after'] } : { refused },
      )
    })
    socket.once('error', () => resolve({ refused: 0 }))
  })
}

// The per-user cap of the test gateway, smaller than the default to keep the tests short.
const CAP = 4

// A connection over the cap: the gateway upgrades it only to close it with a code, relaying nothing.
function capped(cookie: string): Promise<{ code: number; messages: number }> {
  return new Promise((resolve, reject) => {
    const socket = new WebSocket(`ws://127.0.0.1:${gatewayPort}${BUS_PATH}`, {
      origin: ORIGIN,
      headers: { cookie },
    })
    clients.push(socket)
    let messages = 0
    socket.on('message', () => messages++)
    socket.once('close', (code) => resolve({ code, messages }))
    socket.once('unexpected-response', (_request, response) =>
      reject(new Error(`refused with HTTP ${response.statusCode}`)),
    )
  })
}

beforeEach(async () => {
  clients = []
  upstreams = []
  aCount = 0
  bCount = 0
  aHeaders = {}
  bHeaders = {}
  revoked = new Set()
  refuseBackendA = false
  stallBackendA = false
  sessionStoreFails = false
  sessionCheckHangs = false
  sessionChecksWaiting = 0
  stalledSockets = new Set()
  backendA = privateBackend('a', TOKEN_A, (headers) => {
    aCount++
    aHeaders = headers
  })
  backendB = privateBackend('b', TOKEN_B, (headers) => {
    bCount++
    bHeaders = headers
  })
  const aPort = await listen(backendA)
  const bPort = await listen(backendB)
  gateway = createServer((_req, res) => res.writeHead(404).end())
  gatewayPort = await listen(gateway)
  const hosts = new Map<string, GatewayHost>([
    [
      'a',
      {
        userId: 'a',
        backend: `http://127.0.0.1:${aPort}`,
        backendOrigin: 'http://gateway.internal',
        backendToken: TOKEN_A,
      },
    ],
    [
      'b',
      {
        userId: 'b',
        backend: `http://127.0.0.1:${bPort}`,
        backendOrigin: 'http://gateway.internal',
        backendToken: TOKEN_B,
      },
    ],
  ])
  disconnectAll = attachGateway(gateway, {
    publicHost: `127.0.0.1:${gatewayPort}`,
    publicOrigin: ORIGIN,
    hosts,
    recheckMs: RECHECK_MS,
    heartbeatMs: HEARTBEAT_MS,
    maxConnectionsPerUser: CAP,
    upstreamHandshakeMs: HANDSHAKE_MS,
    authenticate: async (request): Promise<GatewaySession | null> => {
      // This is a test-only session store stub, not production login logic.
      const match = /(?:^|;\s*)sid=(a|b)(?:;|$)/.exec(request.headers.cookie ?? '')
      const userId = match?.[1]
      const instance = /(?:^|;\s*)instance=([0-9]+)(?:;|$)/.exec(request.headers.cookie ?? '')?.[1]
      return userId ? { userId, sessionId: instance ? `${userId}-${instance}` : userId } : null
    },
    sessionValid: async (session) => {
      if (sessionStoreFails) throw new Error('fixture session store failure')
      if (sessionCheckHangs) {
        sessionChecksWaiting++
        return new Promise<boolean>(() => {})
      }
      return !revoked.has(session.sessionId)
    },
  }).disconnectAll
})

afterEach(async () => {
  for (const socket of stalledSockets) socket.destroy()
  // Every socket is closed, and seen closed, before the servers go, so that nothing a test opened
  // outlives it.
  const sockets = [...clients.splice(0), ...upstreams.splice(0)]
  for (const socket of sockets) socket.terminate()
  await Promise.all(sockets.map((socket) => closeOf(socket, 1000, 'test socket did not close')))
  await Promise.all(
    [gateway, backendA, backendB].map(
      (server) =>
        new Promise<void>((resolve) => {
          server.closeAllConnections()
          server.close(() => resolve())
        }),
    ),
  )
})

describe('private Synapse WebSocket gateway', () => {
  it('rejects invalid connection options before installing the upgrade handler', () => {
    for (const invalid of [
      { heartbeatMs: 0 },
      { flowOptions: { highWaterBytes: 1, lowWaterBytes: 2 } },
    ]) {
      const isolated = createServer()
      expect(() =>
        attachGateway(isolated, {
          publicHost: '127.0.0.1:12345',
          publicOrigin: ORIGIN,
          hosts: new Map(),
          authenticate: async () => null,
          sessionValid: async () => false,
          ...invalid,
        }),
      ).toThrow()
      expect(isolated.listenerCount('upgrade')).toBe(0)
    }
  })

  it('handles a raw socket error during an upgrade without crashing the gateway', async () => {
    const observed = new Promise<void>((resolve) => {
      gateway.prependOnceListener('upgrade', (_req, socket) => {
        queueMicrotask(() => {
          socket.destroy(new Error('fixture connection reset'))
          resolve()
        })
      })
    })
    const raw = createConnection(gatewayPort, '127.0.0.1')
    raw.on('error', () => raw.destroy())
    try {
      raw.write(
        [
          `GET ${BUS_PATH} HTTP/1.1`,
          `Host: 127.0.0.1:${gatewayPort}`,
          `Origin: ${ORIGIN}`,
          'Connection: Upgrade',
          'Upgrade: websocket',
          'Sec-WebSocket-Version: 13',
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
          'Cookie: sid=a',
          '',
          '',
        ].join('\r\n'),
      )
      await observed
      const result = await connect('sid=b')
      if (!('socket' in result)) throw new Error('gateway did not survive socket error')
      expect(await result.next()).toEqual({ kind: 'hello', from: 'b' })
    } finally {
      raw.destroy()
    }
  })

  it("ends every user's relayed connections on disconnectAll and frees their slots", async () => {
    const a = await connect('sid=a; instance=1')
    const b = await connect('sid=b; instance=1')
    if (!('socket' in a) || !('socket' in b)) throw new Error('fixture connections failed')
    await a.next()
    await b.next()
    const closed = [a, b].map(
      (result) => new Promise<void>((resolve) => result.socket.once('close', () => resolve())),
    )
    disconnectAll()
    await Promise.all(closed)
    const again = await connect('sid=a; instance=2')
    if (!('socket' in again)) throw new Error('slot was not released')
    expect(await again.next()).toEqual({ kind: 'hello', from: 'a' })
  })

  it('releases the connection slot when the upstream closes first', async () => {
    for (let instance = 1; instance <= 5; instance++) {
      const result = await connect(`sid=a; instance=${instance}`)
      if (!('socket' in result)) throw new Error('connection slot was not released')
      await result.next()
      const upstream = upstreams[upstreams.length - 1]
      if (!upstream) throw new Error('missing backend socket')
      const closed = new Promise<void>((resolve) => {
        result.socket.once('close', resolve)
      })
      upstream.terminate()
      await closed
    }
  })

  it('returns 502 for a refusing backend without exhausting the user connection slots', async () => {
    refuseBackendA = true
    for (let instance = 1; instance <= 5; instance++) {
      expect(await connect(`sid=a; instance=${instance}`)).toEqual({ refused: 502 })
    }
    refuseBackendA = false
    const result = await connect('sid=a; instance=6')
    if (!('socket' in result)) throw new Error('backend recovery failed')
    expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
  })

  it('times out a stalled backend handshake and releases the connection slot', async () => {
    stallBackendA = true
    const started = Date.now()
    expect(await connect('sid=a; instance=1')).toEqual({ refused: 502 })
    // Refused by the handshake timeout the gateway was given, not the default 5 s.
    expect(Date.now() - started).toBeLessThan(within(HANDSHAKE_MS))
    stallBackendA = false
    for (let instance = 2; instance <= 5; instance++) {
      const result = await connect(`sid=a; instance=${instance}`)
      if (!('socket' in result)) throw new Error('connection slot was not released after timeout')
      expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
    }
    expect(await capped('sid=a; instance=6')).toEqual({ code: CLOSE_TOO_MANY, messages: 0 })
  })

  it('refuses a shared Node backend for separate authenticated accounts', () => {
    const shared = 'http://127.0.0.1:43210'
    const hosts = new Map<string, GatewayHost>([
      [
        'a',
        {
          userId: 'a',
          backend: shared,
          backendOrigin: 'http://gateway.internal',
          backendToken: TOKEN_A,
        },
      ],
      [
        'b',
        {
          userId: 'b',
          backend: shared + '/',
          backendOrigin: 'http://gateway.internal',
          backendToken: TOKEN_B,
        },
      ],
    ])
    const isolated = createServer()
    expect(() =>
      attachGateway(isolated, {
        publicHost: '127.0.0.1:12345',
        publicOrigin: ORIGIN,
        hosts,
        authenticate: async () => null,
        sessionValid: async () => false,
      }),
    ).toThrow('gateway accounts must not share a private backend')
  })

  it('refuses a mismatched account-to-host ownership mapping', () => {
    const isolated = createServer()
    expect(() =>
      attachGateway(isolated, {
        publicHost: '127.0.0.1:12345',
        publicOrigin: ORIGIN,
        hosts: new Map([
          [
            'a',
            {
              userId: 'b',
              backend: 'http://127.0.0.1:43210',
              backendOrigin: 'http://gateway.internal',
              backendToken: TOKEN_A,
            },
          ],
        ]),
        authenticate: async () => null,
        sessionValid: async () => false,
      }),
    ).toThrow('gateway host mapping user does not match its account')
  })

  it('routes an authenticated user to their own host and preserves the Synapse message payload', async () => {
    const result = await connect('sid=a', { 'x-user-id': 'b', [TOKEN_HEADER]: TOKEN_B })
    if (!('socket' in result)) throw new Error('gateway refused the authenticated session')
    const { socket } = result
    expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
    const reply = result.next()
    socket.send(JSON.stringify({ kind: 'request', id: 'one', params: {} }))
    expect(await reply).toEqual({ kind: 'request', id: 'one', params: {} })
    expect(aCount).toBe(1)
    expect(bCount).toBe(0)
    expect(aHeaders.cookie).toBeUndefined()
    expect(aHeaders['x-user-id']).toBeUndefined()
    expect(aHeaders[TOKEN_HEADER]).toBe(TOKEN_A)
  })

  it('routes the other user to their own backend', async () => {
    const result = await connect('sid=b')
    if (!('socket' in result)) throw new Error('gateway refused the authenticated session')
    expect(await result.next()).toEqual({ kind: 'hello', from: 'b' })
    expect(aCount).toBe(0)
    expect(bCount).toBe(1)
    expect(bHeaders[TOKEN_HEADER]).toBe(TOKEN_B)
  })

  it('survives a malformed frame on a connection refused for too many connections', async () => {
    const held = await Promise.all([1, 2, 3, 4].map((n) => connect(`sid=a; instance=${n}`)))
    for (const result of held) {
      if (!('socket' in result)) throw new Error('expected initial connections')
      expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
    }
    // A fifth login of the same account is upgraded only to be closed with CLOSE_TOO_MANY. Right
    // behind the handshake it sends a masked, empty frame with the reserved opcode 3, which ws
    // answers by emitting 'error' on that WebSocket.
    const raw = createConnection(gatewayPort, '127.0.0.1')
    raw.on('error', () => raw.destroy())
    const closed = new Promise<void>((resolve) => raw.once('close', () => resolve()))
    let answer = ''
    raw.on('data', (chunk: Buffer) => (answer += chunk.toString('latin1')))
    try {
      raw.write(
        [
          `GET ${BUS_PATH} HTTP/1.1`,
          `Host: 127.0.0.1:${gatewayPort}`,
          `Origin: ${ORIGIN}`,
          'Connection: Upgrade',
          'Upgrade: websocket',
          'Sec-WebSocket-Version: 13',
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
          'Cookie: sid=a; instance=5',
          '',
          '',
        ].join('\r\n'),
      )
      await until(
        async () => (answer.startsWith('HTTP/1.1 101') ? true : null),
        10,
        1000,
        'the connection over the cap was not upgraded',
      )
      raw.write(Buffer.from([0x83, 0x80, 0x01, 0x02, 0x03, 0x04]))
      await closed
    } finally {
      raw.destroy()
    }
    // Still serving: the other user's relay carries messages, and the held ones stay open.
    const other = await connect('sid=b')
    if (!('socket' in other)) throw new Error('gateway did not survive the malformed frame')
    expect(await other.next()).toEqual({ kind: 'hello', from: 'b' })
    other.socket.send(JSON.stringify({ kind: 'echo' }))
    expect(await other.next()).toEqual({ kind: 'echo' })
    const first = held[0]
    if (first === undefined || !('socket' in first))
      throw new Error('expected open first connection')
    expect(first.socket.readyState).toBe(WebSocket.OPEN)
  })

  it('ends a relayed connection when its session check fails, and never checks twice at once', async () => {
    const result = await connect('sid=b')
    if (!('socket' in result)) throw new Error('expected a connection')
    expect(await result.next()).toEqual({ kind: 'hello', from: 'b' })
    sessionStoreFails = true
    await closeOf(result.socket, within(RECHECK_MS, 2), 'a failed session check did not end it')
    sessionStoreFails = false

    const held = await connect('sid=b')
    if (!('socket' in held)) throw new Error('expected a connection')
    expect(await held.next()).toEqual({ kind: 'hello', from: 'b' })
    sessionCheckHangs = true
    await until(
      async () => (sessionChecksWaiting > 0 ? true : null),
      RECHECK_MS,
      within(RECHECK_MS, 2),
      'no session check started',
    )
    // Several intervals later, the one unanswered check is still the only one.
    await new Promise((resolve) => setTimeout(resolve, RECHECK_MS * 5))
    expect(sessionChecksWaiting).toBe(1)
    expect(held.socket.readyState).toBe(WebSocket.OPEN)
  })

  it('frees the slot of a browser that leaves while the backend handshake is pending', async () => {
    stallBackendA = true
    for (let instance = 1; instance <= CAP + 1; instance++) {
      const socket = new WebSocket(`ws://127.0.0.1:${gatewayPort}${BUS_PATH}`, {
        origin: ORIGIN,
        headers: { cookie: `sid=a; instance=${instance}` },
      })
      socket.on('error', () => undefined)
      await until(
        async () => (stalledSockets.size > 0 ? true : null),
        5,
        within(HANDSHAKE_MS),
        'the backend handshake did not start',
      )
      socket.terminate()
      await new Promise<void>((resolve) => socket.once('close', () => resolve()))
    }
    // Past the handshake timeout too, so that a slot released twice would show as one too many.
    await until(
      async () => (stalledSockets.size === 0 ? true : null),
      HANDSHAKE_MS,
      within(HANDSHAKE_MS, 2),
      'the stalled handshakes did not end',
    )
    stallBackendA = false
    for (let instance = 10; instance < 10 + CAP; instance++) {
      const result = await connect(`sid=a; instance=${instance}`)
      if (!('socket' in result)) throw new Error('a slot was not released by a browser that left')
      expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
    }
    expect(await connect('sid=a; instance=99')).toEqual({ closed: CLOSE_TOO_MANY })
  }, 30_000)

  it('cuts off a refused connection that never answers the close', async () => {
    const held = await Promise.all([1, 2, 3, 4].map((n) => connect(`sid=a; instance=${n}`)))
    for (const result of held) if (!('socket' in result)) throw new Error('expected connections')
    const raw = createConnection(gatewayPort, '127.0.0.1')
    raw.on('error', () => raw.destroy())
    let answer = ''
    raw.on('data', (chunk: Buffer) => (answer += chunk.toString('latin1')))
    try {
      raw.write(
        [
          `GET ${BUS_PATH} HTTP/1.1`,
          `Host: 127.0.0.1:${gatewayPort}`,
          `Origin: ${ORIGIN}`,
          'Connection: Upgrade',
          'Upgrade: websocket',
          'Sec-WebSocket-Version: 13',
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
          'Cookie: sid=a; instance=5',
          '',
          '',
        ].join('\r\n'),
      )
      // The client reads the close frame and answers nothing: the gateway ends it after its grace.
      const started = Date.now()
      await nextEvent(raw, 'close', 1000 + within(RECHECK_MS), 'the silent client was not cut off')
      expect(answer.startsWith('HTTP/1.1 101')).toBe(true)
      expect(Date.now() - started).toBeGreaterThanOrEqual(900)
    } finally {
      raw.destroy()
    }
  })

  it('compresses the browser side and still relays a large message intact', async () => {
    const result = await connect('sid=b')
    if (!('socket' in result)) throw new Error('expected a connection')
    expect(await result.next()).toEqual({ kind: 'hello', from: 'b' })
    expect(result.socket.extensions).toContain('permessage-deflate')
    // About the size of a transcript page: 256 KiB of JSON.
    const page = {
      kind: 'page',
      lines: Array.from({ length: 2048 }, (_, i) => `line ${i} `.repeat(14)),
    }
    result.socket.send(JSON.stringify(page))
    expect(await result.next()).toEqual(page)
    // The private link to the backend stays uncompressed.
    expect(bHeaders['sec-websocket-extensions']).toBeUndefined()
  })

  it('answers 503, not 403, when the session store fails during an upgrade', async () => {
    sessionStoreFails = true
    expect(await connect('sid=a')).toEqual({ refused: 503 })
    expect(aCount).toBe(0)
  })

  it('refuses unauthenticated and forged-identity requests without contacting a host', async () => {
    expect(await connect(undefined, { 'x-user-id': 'a' })).toEqual({ refused: 401 })
    expect(await connect('sid=invalid')).toEqual({ refused: 401 })
    expect(aCount).toBe(0)
    expect(bCount).toBe(0)
  })

  it('refuses a foreign browser Origin before authenticating', async () => {
    expect(await connect('sid=a', {}, 'https://attacker.example')).toEqual({ refused: 403 })
    expect(aCount).toBe(0)
    expect(bCount).toBe(0)
  })

  it('rejects a forged public Host even with a valid session', async () => {
    expect(await connect('sid=a', { host: 'untrusted.example' })).toEqual({ refused: 403 })
    expect(aCount).toBe(0)
    expect(bCount).toBe(0)
  })

  it('cannot connect directly to the private backend without its gateway credential', async () => {
    const aPort = (backendA.address() as { port: number }).port
    const result = await new Promise<number>((resolve) => {
      const socket = new WebSocket(`ws://127.0.0.1:${aPort}${BUS_PATH}`, { origin: ORIGIN })
      clients.push(socket)
      socket.once('unexpected-response', (_request, response) => resolve(response.statusCode ?? 0))
      socket.once('error', () => resolve(0))
    })
    expect(result).toBe(401)
    expect(aCount).toBe(0)
  })

  it('tells a connection over the per-user cap why it is closed, and frees slots on close', async () => {
    const first = await connect('sid=a; instance=1')
    const second = await connect('sid=a; instance=2')
    const third = await connect('sid=a; instance=3')
    const fourth = await connect('sid=a; instance=4')
    for (const result of [first, second, third, fourth]) {
      if (!('socket' in result)) throw new Error('expected initial connections')
      expect(await result.next()).toEqual({ kind: 'hello', from: 'a' })
    }
    expect(await capped('sid=a; instance=5')).toEqual({ code: CLOSE_TOO_MANY, messages: 0 })
    // The helper the retries below rely on does not take such a connection for an open one.
    expect(await connect('sid=a; instance=5')).toEqual({ closed: CLOSE_TOO_MANY })
    const other = await connect('sid=b')
    if (!('socket' in other)) throw new Error('other user incorrectly blocked')
    expect(await other.next()).toEqual({ kind: 'hello', from: 'b' })
    // Closed connections must free the slot for a legitimate reconnect.
    if (!('socket' in first)) throw new Error('expected open first connection')
    first.socket.terminate()
    await new Promise<void>((resolve) => first.socket.once('close', resolve))
    // The gateway frees the slot when it sees the close, at the latest at its next heartbeat.
    const reconnect = await until(
      async () => {
        const attempt = await connect('sid=a; instance=6')
        return 'socket' in attempt ? attempt : null
      },
      RECHECK_MS,
      within(HEARTBEAT_MS, 2),
      'reconnect did not reclaim freed slot',
    )
    expect(await reconnect.next()).toEqual({ kind: 'hello', from: 'a' })
  })

  it('replaces only a previous socket from the same login session at capacity', async () => {
    const first = await connect('sid=a; instance=1')
    const second = await connect('sid=a; instance=2')
    const third = await connect('sid=a; instance=3')
    const fourth = await connect('sid=a; instance=4')
    for (const result of [first, second, third, fourth]) {
      if (!('socket' in result)) throw new Error('initial connection refused')
      await result.next()
    }
    if (!('socket' in first) || !('socket' in second)) {
      throw new Error('missing initial WebSocket')
    }
    // Replaced at once, as the new socket is admitted, and told why.
    const firstClosed = nextEvent<number>(
      first.socket,
      'close',
      within(RECHECK_MS, 2),
      'old session socket remained open',
    )
    const replacement = await connect('sid=a; instance=1')
    if (!('socket' in replacement)) throw new Error('same-session reconnect was refused')
    expect(await replacement.next()).toEqual({ kind: 'hello', from: 'a' })
    expect(await firstClosed).toBe(CLOSE_REPLACED)
    expect(second.socket.readyState).toBe(WebSocket.OPEN)
    expect(await capped('sid=a; instance=5')).toEqual({ code: CLOSE_TOO_MANY, messages: 0 })
  })

  it('tears down both gateway sides after an actual missed heartbeat, then permits reconnect', async () => {
    const result = await connect('sid=a', {}, ORIGIN, false)
    if (!('socket' in result)) throw new Error('gateway refused authenticated session')
    await result.next()
    const backend = upstreams[upstreams.length - 1]
    if (!backend) throw new Error('missing backend socket')
    // A missed pong is noticed at the second heartbeat after the last answered one.
    const closed = (socket: WebSocket) =>
      closeOf(socket, within(HEARTBEAT_MS, 2), 'gateway did not close both sockets')
    await Promise.all([closed(result.socket), closed(backend)])
    const reconnected = await connect('sid=a')
    if (!('socket' in reconnected)) throw new Error('heartbeat shutdown did not free user slot')
    expect(await reconnected.next()).toEqual({ kind: 'hello', from: 'a' })
  })

  it('closes an existing WebSocket when its server-side session is revoked', async () => {
    const result = await connect('sid=a')
    if (!('socket' in result)) throw new Error('gateway refused the authenticated session')
    await result.next()
    // A revocation is seen at the next recheck.
    const closed = closeOf(result.socket, within(RECHECK_MS, 2), 'revoked socket remained open')
    revoked.add('a')
    await closed
  })
})
