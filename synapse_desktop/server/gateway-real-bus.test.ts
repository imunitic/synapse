// Real Synapse Node bus behind the detached authenticated gateway.
// Only the operating-system PTY is replaced with an in-memory fake.
// No remote host mode, public listener, real shell or agent is started.
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import { createServer, type Server } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { WebSocket } from 'ws'
import { BUS_PATH } from '../shared/constants.ts'
import { attachBus, GATEWAY_MAX_MESSAGE_BYTES } from './bus.ts'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { hashGatewayPassword } from './gateway-password-verifier.ts'
import { createGatewaySessions, sessionCookie } from './gateway-sessions.ts'
import { createNoteRuns } from './note-runs.ts'
import { createSessions } from './terminal-sessions.ts'
import type { TranscriptEvents } from './transcripts.ts'

const ORIGIN = 'https://synapse.example.test'
const BACKEND_ORIGIN = 'http://gateway.internal'
const TOKEN = 'gateway-owned-integration-token'
const servers: Server[] = []
const clients: WebSocket[] = []
const directories: string[] = []

async function listen(server: Server): Promise<number> {
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('invalid test socket')
  servers.push(server)
  return address.port
}

afterEach(async () => {
  for (const socket of clients) socket.terminate()
  clients.length = 0
  for (const server of servers.splice(0).reverse()) {
    server.closeAllConnections()
    await new Promise<void>((resolve) => server.close(() => resolve()))
  }
  await Promise.all(directories.splice(0).map((dir) => rm(dir, { recursive: true, force: true })))
})
// A real bus and its terminal sessions behind the private gateway, with a fake PTY and a
// transcript watcher whose events the test sends itself.
async function stack(options: { maxMessageBytes?: number } = {}) {
  const home = await mkdtemp(join(tmpdir(), 'synapse-gateway-bus-'))
  directories.push(home)
  const work = join(home, 'work')
  await mkdir(work)
  const configFile = join(home, 'config.json')
  await writeFile(
    configFile,
    JSON.stringify({ workDir: work, definitionPaths: [], defaultHarness: null }),
  )
  let output: ((text: string) => void) | undefined
  let killed = false
  const transcripts: TranscriptEvents[] = []
  const sessions = createSessions({
    environment: { env: {}, home },
    configFile,
    sessionsRoot: join(home, 'sessions'),
    maxTerminals: 2,
    plan: async () => ({ command: 'fake-shell', args: [], env: {}, loaded: false, note: '' }),
    spawn: () => ({
      onData: (listener) => {
        output = listener
      },
      onExit: () => undefined,
      write: (data) => output?.(data),
      resize: () => undefined,
      kill: () => {
        killed = true
      },
      signal: () => undefined,
    }),
    watch: ({ events }) => {
      transcripts.push(events)
      return {
        stop: () => undefined,
        poll: async () => undefined,
        register: () => undefined,
      }
    },
  })
  const backend = createServer((_req, res) => res.writeHead(404).end())
  const allowedHosts = new Set<string>()
  attachBus(backend, {
    policy: {
      allowedHosts,
      allowedOrigins: new Set([BACKEND_ORIGIN]),
      token: TOKEN,
    },
    sessions,
    context: {
      environment: { env: { XDG_CONFIG_HOME: join(home, 'xdg') }, home },
      configFile,
      runCli: async () => ({ code: 0, stdout: '', stderr: '' }),
      openFile: async () => {
        throw new Error('opening files disabled in gateway integration test')
      },
      runs: {
        start: async () => {
          throw new Error('agent execution disabled in gateway integration test')
        },
        continueRun: () =>
          Promise.reject(new Error('agent execution disabled in gateway integration test')),
        stop: () => {
          throw new Error('agent execution disabled in gateway integration test')
        },
        stopAll: () => undefined,
      },
      agent: async () => {
        throw new Error('agent execution disabled in gateway integration test')
      },
      noteRuns: createNoteRuns(),
      noteSession: async () => {
        throw new Error('agent execution disabled in gateway integration test')
      },
    },
    report: () => undefined,
    ...options,
  })
  const backendPort = await listen(backend)
  allowedHosts.add(`127.0.0.1:${backendPort}`)

  const gateway = createServer()
  const gatewayPort = await listen(gateway)
  const gatewayHost = `127.0.0.1:${gatewayPort}`
  const auth = createGatewaySessions()
  const issued = auth.issue('fixture-user')
  attachPrivateGateway(gateway, {
    publicHost: gatewayHost,
    publicOrigin: ORIGIN,
    sessions: auth,
    accounts: [
      {
        username: 'fixture-user',
        userId: 'fixture-user',
        passwordHash: await hashGatewayPassword('fixture-only-password'),
      },
    ],
    hosts: new Map([
      [
        'fixture-user',
        {
          userId: 'fixture-user',
          backend: `http://127.0.0.1:${backendPort}`,
          backendOrigin: BACKEND_ORIGIN,
          backendToken: TOKEN,
        },
      ],
    ]),
    assets: new Map([['/', { content: '<html></html>', contentType: 'text/html' }]]),
  })
  const cookie = sessionCookie(issued.token).split(';')[0] ?? ''
  return { home, gatewayPort, cookie, transcripts, killed: () => killed }
}

// A browser's bus connection through the gateway, and the messages it receives in order.
async function connectBus(gatewayPort: number, cookie: string) {
  const socket = new WebSocket(`ws://127.0.0.1:${gatewayPort}${BUS_PATH}`, {
    origin: ORIGIN,
    headers: { Cookie: cookie },
  })
  clients.push(socket)
  const queue: unknown[] = []
  // The size of each message received, as sent on the wire.
  const frames: number[] = []
  const waiters: Array<(value: unknown) => void> = []
  socket.on('message', (data) => {
    frames.push(Buffer.byteLength(String(data)))
    const message: unknown = JSON.parse(String(data))
    const waiter = waiters.shift()
    if (waiter) waiter(message)
    else queue.push(message)
  })
  const next = () =>
    new Promise<unknown>((resolve, reject) => {
      const value = queue.shift()
      if (value !== undefined) return resolve(value)
      const timeout = setTimeout(() => reject(new Error('real bus reply timeout')), 5000)
      waiters.push((message) => {
        clearTimeout(timeout)
        resolve(message)
      })
    })
  await new Promise<void>((resolve, reject) => {
    socket.once('open', () => resolve())
    socket.once('error', reject)
  })
  expect(await next()).toMatchObject({ kind: 'hello', capabilities: { host: 'node' } })
  return { socket, next, frames }
}

describe('authenticated gateway to real Node bus', () => {
  it('fails only the call whose answer is too large for the gateway, keeping the connection', async () => {
    const { home, gatewayPort, cookie } = await stack({
      maxMessageBytes: GATEWAY_MAX_MESSAGE_BYTES,
    })
    await mkdir(join(home, 'work', 'pipelines'), { recursive: true })
    const big = join(home, 'work', 'pipelines', 'big.txt')
    await writeFile(big, 'x'.repeat(2 * 1024 * 1024))
    const small = join(home, 'work', 'pipelines', 'small.txt')
    await writeFile(small, 'small')
    const { socket, next } = await connectBus(gatewayPort, cookie)
    const read = (id: string, path: string) =>
      socket.send(JSON.stringify({ kind: 'request', id, name: 'fs.read', params: { path } }))
    read('big', big)
    expect(await next()).toMatchObject({ kind: 'reply', id: 'big', error: { code: 'too_large' } })
    expect(socket.readyState).toBe(WebSocket.OPEN)
    read('small', small)
    expect(await next()).toMatchObject({ kind: 'reply', id: 'small', result: { text: 'small' } })
    // A terminal on the same connection still answers.
    socket.send(
      JSON.stringify({
        kind: 'request',
        id: 'start',
        name: 'terminal.start',
        params: { session: 'after', title: 'After', kind: 'Shell', cwd: home, cols: 80, rows: 24 },
      }),
    )
    expect(await next()).toMatchObject({ kind: 'reply', id: 'start', result: { session: 'after' } })
    socket.send(
      JSON.stringify({ kind: 'stream', session: 'after', data: { type: 'input', data: 'ping' } }),
    )
    expect(await next()).toMatchObject({ kind: 'stream', data: { type: 'output', data: 'ping' } })
  })

  it('starts a terminal, echoes input, and lists it using real bus handlers', async () => {
    const { home, gatewayPort, cookie, killed } = await stack()
    const { socket, next } = await connectBus(gatewayPort, cookie)
    socket.send(
      JSON.stringify({
        kind: 'request',
        id: 'r1',
        name: 'terminal.start',
        params: {
          session: 'fixture',
          title: 'Fixture',
          kind: 'Shell',
          cwd: home,
          cols: 80,
          rows: 24,
        },
      }),
    )
    expect(await next()).toMatchObject({
      kind: 'reply',
      id: 'r1',
      result: { session: 'fixture', kind: 'Shell' },
    })
    socket.send(
      JSON.stringify({
        kind: 'request',
        id: 'r2',
        name: 'terminal.list',
        params: {},
      }),
    )
    expect(await next()).toMatchObject({
      kind: 'reply',
      id: 'r2',
      result: { sessions: [{ session: 'fixture' }] },
    })
    socket.send(
      JSON.stringify({
        kind: 'stream',
        session: 'fixture',
        data: { type: 'input', data: 'hello' },
      }),
    )
    expect(await next()).toMatchObject({
      kind: 'stream',
      session: 'fixture',
      data: { type: 'output', data: 'hello' },
    })
    // Simulate closing the browser tab: the host-owned terminal must remain.
    const disconnected = new Promise<void>((resolve) => socket.once('close', () => resolve()))
    socket.close()
    await disconnected
    expect(killed()).toBe(false)

    // A new browser connection uses the same authenticated session and must
    // re-attach to the existing terminal, receiving its saved screen snapshot.
    const { socket: returned, next: nextReturned } = await connectBus(gatewayPort, cookie)
    returned.send(
      JSON.stringify({
        kind: 'request',
        id: 'reconnect',
        name: 'terminal.attach',
        params: { session: 'fixture', cols: 80, rows: 24 },
      }),
    )
    // The snapshot can arrive before or after the attachment reply.
    const resumed = [await nextReturned(), await nextReturned()]
    expect(resumed).toContainEqual(
      expect.objectContaining({
        kind: 'reply',
        id: 'reconnect',
        result: expect.objectContaining({ session: 'fixture' }),
      }),
    )
    expect(resumed).toContainEqual(
      expect.objectContaining({
        kind: 'stream',
        session: 'fixture',
        data: expect.objectContaining({
          type: 'snapshot',
          data: expect.stringContaining('hello'),
        }),
      }),
    )
    returned.send(
      JSON.stringify({
        kind: 'stream',
        session: 'fixture',
        data: { type: 'input', data: 'again' },
      }),
    )
    expect(await nextReturned()).toMatchObject({
      kind: 'stream',
      session: 'fixture',
      data: { type: 'output', data: 'again' },
    })
    returned.send(
      JSON.stringify({
        kind: 'request',
        id: 'r3',
        name: 'terminal.close',
        params: { session: 'fixture' },
      }),
    )
    expect(await nextReturned()).toMatchObject({ kind: 'reply', id: 'r3', result: null })
    expect(killed()).toBe(true)
  })

  // A conversation followed overnight grows to megabytes, more than the gateway lets one
  // message carry. It must reach the page in batches, live and again on a reconnect, and leave
  // the connection open.
  it('sends a conversation larger than one gateway frame in batches, and pages it after a reconnect', async () => {
    const { home, gatewayPort, cookie, transcripts } = await stack()
    const first = await connectBus(gatewayPort, cookie)
    first.socket.send(
      JSON.stringify({
        kind: 'request',
        id: 'start',
        name: 'terminal.start',
        params: {
          session: 'fixture',
          title: 'Fixture',
          kind: 'Shell',
          cwd: home,
          cols: 80,
          rows: 24,
        },
      }),
    )
    expect(await first.next()).toMatchObject({ kind: 'reply', id: 'start' })

    const lines = Array.from({ length: 30 }, (_, index) =>
      JSON.stringify({ index, text: 'x'.repeat(100 * 1024) }),
    )
    const tooLarge = JSON.stringify({ text: 'y'.repeat(600 * 1024) })
    transcripts[0]?.onSource({ id: 'conversation', harness: 'Claude', cwd: home })
    transcripts[0]?.onLines('conversation', [...lines.slice(0, 10), tooLarge, ...lines.slice(10)])

    // Every line arrives once, in order, and the oversized one is left out.
    const received = async (bus: Awaited<ReturnType<typeof connectBus>>, until: number) => {
      const got: string[] = []
      while (got.length < until) {
        const message = (await bus.next()) as {
          kind: string
          data?: { type?: string; lines?: string[] }
        }
        if (message.kind === 'stream' && message.data?.type === 'transcript') {
          got.push(...(message.data.lines ?? []))
        }
      }
      return got
    }
    expect(await received(first, lines.length)).toEqual(lines)
    expect(Math.max(...first.frames)).toBeLessThan(1024 * 1024)

    first.socket.close()
    await new Promise<void>((resolve) => first.socket.once('close', () => resolve()))
    // Two lines are written while the browser is away.
    const missed = ['{"missed":1}', '{"missed":2}']
    transcripts[0]?.onLines('conversation', missed)

    const second = await connectBus(gatewayPort, cookie)
    const send = (message: unknown) => second.socket.send(JSON.stringify(message))
    send({
      kind: 'request',
      id: 'attach',
      name: 'terminal.attach',
      params: { session: 'fixture', cols: 80, rows: 24 },
    })
    // The workspace is answered while the terminal is attached again.
    send({ kind: 'request', id: 'list', name: 'terminal.list', params: {} })
    type Message = {
      kind: string
      id?: string
      data?: { type?: string; lines?: string[]; from?: number; first?: number; next?: number }
    }
    const until = async (match: (message: Message) => boolean) => {
      for (;;) {
        const message = (await second.next()) as Message
        if (match(message)) return message
      }
    }
    let source: Message | undefined
    let listed = false
    while (source === undefined || !listed) {
      const message = await until(
        (m) => m.data?.type === 'transcript-source' || (m.kind === 'reply' && m.id === 'list'),
      )
      if (message.kind === 'reply') listed = true
      else source = message
    }
    // The attach names the conversation and sends none of its lines.
    expect(source.data).toMatchObject({ first: 0, next: lines.length + missed.length })

    // The page has lines up to 30 and asks only for what it missed.
    const page = (query: { before?: number; after?: number }) => {
      send({
        kind: 'stream',
        session: 'fixture',
        data: { type: 'transcript-page', id: 'conversation', ...query },
      })
      return until((m) => m.data?.type === 'transcript-page')
    }
    expect((await page({ after: lines.length })).data).toMatchObject({
      lines: missed,
      from: lines.length,
    })

    // A page that has nothing reads the whole history back, most recent first, page by page.
    const history: string[] = []
    let answer = await page({})
    for (;;) {
      history.unshift(...(answer.data?.lines ?? []))
      if ((answer.data?.from ?? 0) === 0) break
      answer = await page({ before: answer.data?.from ?? 0 })
    }
    expect(history).toEqual([...lines, ...missed])
    expect(Math.max(...second.frames)).toBeLessThan(1024 * 1024)

    // The connection is still open and the terminal still answers.
    send({ kind: 'stream', session: 'fixture', data: { type: 'input', data: 'again' } })
    expect(await until((m) => m.data?.type === 'output')).toMatchObject({
      data: { type: 'output', data: 'again' },
    })
  })
})
