import { chmod, lstat, mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { delimiter, join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { Bus } from '../shared/bus.ts'
import { serve, type Connection } from '../shared/dispatch.ts'
import { linkPair } from '../shared/link.ts'
import type { Params } from '../shared/messages.ts'
import type { TerminalHostStream } from '../shared/terminal.ts'
import { terminalHandlers, terminalStream } from './terminal-bus.ts'
import { createSessions, DETACHED_TTL_MS, type Sessions, type Sink } from './terminal-sessions.ts'
import {
  defaultPlan,
  spawnPty,
  type EndSignal,
  type Pty,
  type SpawnPty,
  type TerminalDeps,
} from './terminal.ts'
import type { Registration, TranscriptEvents, Watcher } from './transcripts.ts'

class FakeWatcher implements Watcher {
  registered: [string, Registration][] = []
  stopped = false
  poll() {
    return Promise.resolve()
  }
  register(id: string, registration: Registration) {
    this.registered.push([id, registration])
  }
  stop() {
    this.stopped = true
  }
}

class FakePty implements Pty {
  written: string[] = []
  resized: [number, number][] = []
  killed = false
  signals: EndSignal[] = []
  private ignoresTerminate = false
  private data: ((d: string) => void) | null = null
  private exit: ((e: { exitCode: number }) => void) | null = null
  onData(listener: (d: string) => void) {
    this.data = listener
  }
  onExit(listener: (e: { exitCode: number }) => void) {
    this.exit = listener
  }
  write(d: string) {
    this.written.push(d)
  }
  resize(c: number, r: number) {
    this.resized.push([c, r])
  }
  kill() {
    this.killed = true
  }
  signal(kind: EndSignal) {
    this.signals.push(kind)
    if (kind === 'kill' || !this.ignoresTerminate) this.end(kind === 'kill' ? 137 : 143)
  }
  ignoreTerminate() {
    this.ignoresTerminate = true
  }
  print(d: string) {
    this.data?.(d)
  }
  end(code: number) {
    this.exit?.({ exitCode: code })
  }
}

let dir: string
let ptys: FakePty[]
let spawned: {
  file: string
  args: string[]
  cwd: string
  env: Record<string, string>
  cols: number
  rows: number
}[]
let maxTerminals: number
let failSpawn: boolean
let watchers: FakeWatcher[]
let watchEvents: TranscriptEvents[]
let watchDirs: string[]
let sessions: Sessions
let expiries: { ms: number; action: () => void; cancelled: boolean }[]
let connections: { close: () => void }[]
let counter: number
// What the login shell is said to export; null, as when it cannot be read, until a test sets it.
let login: Record<string, string> | null
let loginReads: number
// Plans the sessions in place of the stand-in, until a test sets it.
let realPlan: TerminalDeps['plan'] | null

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-terminal-'))
  ptys = []
  spawned = []
  maxTerminals = 8
  failSpawn = false
  watchers = []
  watchEvents = []
  watchDirs = []
  expiries = []
  connections = []
  counter = 0
  login = null
  loginReads = 0
  realPlan = null
  await writeFile(
    join(dir, 'config.json'),
    JSON.stringify({
      workDir: '/work',
      definitionPaths: [],
      defaultHarness: null,
      env: { FROM_APP: 'yes' },
      recentVaults: [],
    }),
  )
  const spawn: SpawnPty = (file, args, options) => {
    if (failSpawn) throw new Error('no such program')
    spawned.push({ file, args, ...options })
    const pty = new FakePty()
    ptys.push(pty)
    return pty
  }
  sessions = createSessions({
    environment: {
      env: {
        PATH: '/usr/bin',
        INHERITED: 'i',
        CLAUDE_EFFORT: 'high',
        CLAUDECODE: '1',
        SYNAPSE_DESKTOP_AGENT: '1',
        CLAUDE_CODE_CHILD_SESSION: '1',
        CLAUDE_CODE_MESSAGING_TOKEN: 'secret',
        SYNAPSE_DESKTOP_TOKEN: 'the page',
      },
      home: dir,
    },
    configFile: join(dir, 'config.json'),
    spawn,
    terminalEnvironment: { SYNAPSE_DESKTOP_LINKS: 'http://127.0.0.1:1/links' },
    plan: (kind) =>
      realPlan?.(kind) ??
      Promise.resolve({
        command: kind.toLowerCase(),
        args: ['--injected'],
        env: { PLAN_ENV: 'p' },
        loaded: true,
        note: 'loaded for this session',
      }),
    get maxTerminals() {
      return maxTerminals
    },
    sessionsRoot: join(dir, 'sessions'),
    loginEnvironment: () => {
      loginReads += 1
      return Promise.resolve(login)
    },
    watch: (options) => {
      const watcher = new FakeWatcher()
      watchers.push(watcher)
      watchEvents.push(options.events)
      watchDirs.push(options.dir)
      return watcher
    },
    schedule: (action, ms) => {
      const entry = { ms, action, cancelled: false }
      expiries.push(entry)
      return () => {
        entry.cancelled = true
      }
    },
  })
})

afterEach(async () => {
  for (const connection of connections) connection.close()
  await rm(dir, { recursive: true, force: true })
})

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

async function until(done: () => boolean, ms = 2000): Promise<void> {
  const end = Date.now() + ms
  while (!done()) {
    if (Date.now() > end) throw new Error('timed out')
    await sleep(5)
  }
}

interface Client {
  bus: Bus
  close: () => void
  // What came on the stream of each session.
  streams: Map<string, TerminalHostStream[]>
  watch: (session: string) => TerminalHostStream[]
}

// A connection to the sessions, as the host's bus makes one.
function connect(owner = 'local'): Client {
  const { client, host } = linkPair()
  let connection: Connection | null = null
  const sink: Sink = { send: (session, message) => connection?.stream(session, message) }
  connection = serve(host, {
    handlers: terminalHandlers(sessions, owner, sink),
    capabilities: { host: 'node', shell: true, installActions: false },
    onStream: terminalStream(sessions, owner, sink),
  })
  host.onClose(() => sessions.detachAll(sink))
  const bus = new Bus(client)
  const streams = new Map<string, TerminalHostStream[]>()
  const watch = (session: string) => {
    let seen = streams.get(session)
    if (seen === undefined) {
      seen = []
      streams.set(session, seen)
      const list = seen
      bus.onStream(session, (data) => list.push(data as TerminalHostStream))
    }
    return seen
  }
  const result = { bus, close: () => client.close(), streams, watch }
  connections.push(result)
  return result
}

type Start = Params<'terminal.start'>

// Asks for a session, and says what it was asked for.
function begin(client: Client, fields: Partial<Start> = {}) {
  const session = fields.session ?? `s${++counter}`
  client.watch(session)
  return client.bus.request('terminal.start', {
    session,
    title: 'Terminal',
    kind: 'Claude',
    cwd: dir,
    cols: 100,
    rows: 30,
    ...fields,
  } as Start)
}

const refused = (request: Promise<unknown>) =>
  request.then(
    () => null,
    (error: { code: string; message: string }) => error,
  )

describe('a session started with a task from an older page', () => {
  it('starts the harness without a prompt: the task is not a field any more', async () => {
    await begin(connect(), { task: 'rebuild-diff' } as unknown as Partial<Start>)
    const args = spawned[0]?.args ?? []
    expect(args.slice(0, 2)).toEqual(['--injected', '--session-id'])
    expect(args).toHaveLength(3)
  })
})

describe('an interactive run of a pipeline', () => {
  const run = (fields: Partial<Start>) => ({ kind: 'Pipeline', ...fields }) as Partial<Start>

  it('starts synapse-pipeline with an id of its own, which the page is told', async () => {
    const info = await begin(connect(), run({ pipeline: 'Develop_Review_Loop' }))
    expect(info.executionId).toMatch(/^exec-[0-9a-f]{8}$/)
    const args = spawned[0]?.args ?? []
    expect(args.slice(0, 4)).toEqual(['--injected', 'run', 'Develop_Review_Loop', '--interactive'])
    expect(args.slice(4, 6)).toEqual(['--id', info.executionId])
    expect(args).not.toContain('--input')
  })

  it("gives the input in a file, since the terminal is the harness's", async () => {
    await begin(connect(), run({ pipeline: 'Dev', input: { task: 'add a flag' } }))
    const args = spawned[0]?.args ?? []
    const file = args[args.indexOf('--input') + 1] ?? ''
    expect(file.startsWith(join(dir, 'sessions'))).toBe(true)
    expect(JSON.parse(await readFile(file, 'utf8'))).toEqual({ task: 'add a flag' })
  })

  it('an interactive run given a name is started with --name', async () => {
    const info = await begin(connect(), run({ pipeline: 'Dev', runName: 'Fix login' }))
    const args = spawned[0]?.args ?? []
    expect(args.slice(4, 8)).toEqual(['--id', info.executionId, '--name', 'Fix login'])
  })

  it('an interactive run given a selection is started with its flags, and none gives none', async () => {
    await begin(connect(), run({ pipeline: 'Dev' }))
    expect(spawned[0]?.args).not.toContain('--harness')
    await begin(
      connect(),
      run({
        session: 's2',
        pipeline: 'Dev',
        selection: { harness: 'Codex', model: 'm', effort: 'high' },
      }),
    )
    const args = spawned[1]?.args ?? []
    expect(args.slice(args.indexOf('--harness'))).toEqual([
      '--harness',
      'codex',
      '--model',
      'm',
      '--effort',
      'high',
    ])
  })

  it('is refused without a pipeline, with a session to resume, and for any other kind', async () => {
    for (const [fields, message] of [
      [run({}), 'an interactive run needs a pipeline'],
      [run({ pipeline: 'Dev', resume: 'abc' }), 'a pipeline has no session to resume'],
      [{ pipeline: 'Dev', kind: 'Shell' } as const, 'only an interactive run takes a pipeline'],
    ] as const) {
      expect(await refused(begin(connect(), fields))).toMatchObject({ message })
    }
    expect(spawned).toEqual([])
  })

  it('does not take a name that is not a name', async () => {
    expect(await refused(begin(connect(), run({ pipeline: '../x; rm -rf /' })))).toMatchObject({
      code: 'bad_request',
    })
    expect(spawned).toEqual([])
  })
})

describe('an attach terminal', () => {
  const attach = (fields: Partial<Start>) => ({ kind: 'Attach', ...fields }) as Partial<Start>

  it('starts synapse-pipeline attach for the run, and shows as that run', async () => {
    const info = await begin(connect(), attach({ executionId: 'exec-1' }))
    expect(spawned[0]?.args).toEqual(['--injected', 'attach', 'exec-1'])
    expect(info).toMatchObject({ kind: 'Pipeline', executionId: 'exec-1' })
  })

  it('is refused without a run, with a pipeline, and a run is refused for any other kind', async () => {
    for (const [fields, message] of [
      [attach({}), 'an attach terminal needs a run'],
      [
        attach({ executionId: 'exec-1', pipeline: 'Dev' }),
        'an attach terminal takes only the run it opens',
      ],
      [
        { kind: 'Pipeline', pipeline: 'Dev', executionId: 'exec-1' } as const,
        'only an attach terminal takes a run',
      ],
    ] as const) {
      expect(await refused(begin(connect(), fields))).toMatchObject({ message })
    }
    expect(spawned).toEqual([])
  })
})

describe('a session that is resumed', () => {
  const resumed = async (kind: Start['kind'], resume: string, index = 0) => {
    await begin(connect(), { kind, resume })
    return spawned[index]?.args ?? []
  }

  it('continues the session by its id, in the way of each harness', async () => {
    expect((await resumed('Claude', 'abc-123')).slice(-2)).toEqual(['--resume', 'abc-123'])
    expect((await resumed('Opencode', 'ses_abc', 1)).slice(-2)).toEqual(['--session', 'ses_abc'])
    expect((await resumed('Codex', 'def-456', 2)).slice(-2)).toEqual(['resume', 'def-456'])
  })

  it('is not given a new session of our own', async () => {
    expect(await resumed('Claude', 'abc-123')).not.toContain('--session-id')
  })

  it('follows a resumed Codex session by id in the home used to launch it', async () => {
    const home = join(dir, 'codex-home')
    login = { CODEX_HOME: home }
    await resumed('Codex', 'def-456')
    expect(spawned[0]?.env.CODEX_HOME).toBe(home)
    expect(watchers[0]?.registered).toEqual([
      [
        'def-456',
        { harness: 'codex', sessionId: 'def-456', cwd: dir, home, startedAt: expect.any(Number) },
      ],
    ])
  })

  it('is refused for a shell, and for an id that could be taken for a flag', async () => {
    const client = connect()
    expect(await refused(begin(client, { kind: 'Shell', resume: 'abc' }))).not.toBeNull()
    expect(
      await refused(begin(client, { resume: '--dangerously-skip-permissions' })),
    ).not.toBeNull()
    expect(spawned).toEqual([])
  })
})

describe('a session', () => {
  it('takes ~ for the home folder in the folder it is asked to start in', async () => {
    // The environment of the test has `dir` as its home.
    await begin(connect(), { kind: 'Shell', cwd: '~' })
    expect(spawned[0]).toMatchObject({ file: 'shell', cwd: dir })
  })

  it('starts the shell in the home folder when no folder is given', async () => {
    await begin(connect(), { kind: 'Shell', cwd: undefined })
    expect(spawned[0]).toMatchObject({ file: 'shell', cwd: dir })
  })

  it('starts the program the plan names, in the folder, with the app variables, and relays what it prints and what is typed', async () => {
    const client = connect()
    const info = await begin(client, { session: 'main' })
    expect(info).toMatchObject({
      session: 'main',
      title: 'Terminal',
      kind: 'Claude',
      cwd: dir,
      loaded: true,
      note: 'loaded for this session',
      exited: null,
    })
    expect(spawned).toHaveLength(1)
    expect(spawned[0]).toMatchObject({ file: 'claude', cwd: dir, cols: 100, rows: 30 })
    // The plan's arguments, then the session the server gives Claude to follow.
    expect(spawned[0]?.args.slice(0, 2)).toEqual(['--injected', '--session-id'])
    // The server's own environment, the variables set in the app, then the plan's.
    expect(spawned[0]?.env).toMatchObject({
      INHERITED: 'i',
      FROM_APP: 'yes',
      PLAN_ENV: 'p',
      TERM: 'xterm-256color',
    })

    ptys[0]?.print('hello')
    await until(() => client.watch('main').length > 0)
    expect(client.watch('main')).toEqual([{ type: 'output', data: 'hello' }])
    client.bus.stream('main', { type: 'input', data: 'ls\r' })
    client.bus.stream('main', { type: 'resize', cols: 120, rows: 40 })
    await until(() => ptys[0]?.resized.length === 1)
    expect(ptys[0]?.written).toEqual(['ls\r'])
    expect(ptys[0]?.resized).toEqual([[120, 40]])
  })

  it('does not hand a terminal the identity of the session the server runs in', async () => {
    await begin(connect())
    expect(spawned[0]?.env).not.toHaveProperty('CLAUDECODE')
    expect(spawned[0]?.env).not.toHaveProperty('CLAUDE_CODE_CHILD_SESSION')
    expect(spawned[0]?.env).not.toHaveProperty('CLAUDE_CODE_MESSAGING_TOKEN')
    // The rest of the environment is as it was.
    expect(spawned[0]?.env).toMatchObject({ INHERITED: 'i', CLAUDE_EFFORT: 'high' })
  })

  it('gives a harness what the login shell exports, under what the app and the plan set', async () => {
    login = {
      PATH: ['/opt/bin', '/usr/bin'].join(delimiter),
      FROM_ZSHRC: 'z',
      PLAN_ENV: 'from the shell',
      FROM_APP: 'from the shell',
      SHLVL: '2',
      PWD: '/somewhere',
      CLAUDECODE: '1',
    }
    await begin(connect(), { resume: '8d6c1e52-0f0a-4b8e-9a51-2f4c9d1e7b3a' })
    expect(spawned[0]?.env).toMatchObject({
      FROM_ZSHRC: 'z',
      PATH: ['/opt/bin', '/usr/bin'].join(delimiter),
      PLAN_ENV: 'p',
      FROM_APP: 'yes',
      TERM: 'xterm-256color',
    })
    for (const name of ['SHLVL', 'PWD', 'CLAUDECODE', 'INHERITED']) {
      expect(spawned[0]?.env).not.toHaveProperty(name)
    }
    expect(loginReads).toBe(1)
  })

  it("gives every terminal the links route, and none the page's token", async () => {
    await begin(connect(), { kind: 'Shell' })
    await begin(connect(), { session: 'second' })
    for (const terminal of spawned) {
      expect(terminal.env).toMatchObject({ SYNAPSE_DESKTOP_LINKS: 'http://127.0.0.1:1/links' })
      expect(terminal.env).not.toHaveProperty('SYNAPSE_DESKTOP_TOKEN')
    }
    expect(spawned).toHaveLength(2)
  })

  it('does not give a shell the login shell environment, since it reads its own files', async () => {
    login = { FROM_ZSHRC: 'z' }
    await begin(connect(), { kind: 'Shell' })
    expect(spawned[0]?.env).not.toHaveProperty('FROM_ZSHRC')
    expect(spawned[0]?.env).toMatchObject({ INHERITED: 'i' })
    expect(loginReads).toBe(0)
  })

  it('gives a harness the app environment when the login shell cannot be read', async () => {
    await begin(connect())
    expect(spawned[0]?.env).toMatchObject({ INHERITED: 'i', PATH: '/usr/bin' })
    expect(loginReads).toBe(1)
  })

  it('says how the program ended, and keeps the session to be read until its tab is closed', async () => {
    const client = connect()
    await begin(client, { session: 'main' })
    ptys[0]?.end(3)
    await until(() => client.watch('main').length > 0)
    expect(client.watch('main')).toEqual([{ type: 'exit', code: 3 }])
    const { sessions: listed } = await client.bus.request('terminal.list', {})
    expect(listed).toMatchObject([{ session: 'main', exited: 3 }])
    expect(watchers[0]?.stopped).toBe(true)
    await client.bus.request('terminal.close', { session: 'main' })
    expect((await client.bus.request('terminal.list', {})).sessions).toEqual([])
    // The program had ended: there is nothing to kill.
    expect(ptys[0]?.killed).toBe(false)
  })

  it('refuses a folder that is not one, a relative path and a program that cannot start', async () => {
    for (const cwd of [join(dir, 'missing'), 'relative/path', join(dir, 'config.json')]) {
      expect(await refused(begin(connect(), { cwd }))).toMatchObject({
        code: 'bad_request',
        message: expect.stringContaining('not a folder'),
      })
    }
    expect(spawned).toEqual([])

    failSpawn = true
    expect(await refused(begin(connect()))).toMatchObject({
      code: 'unavailable',
      message: expect.stringContaining('could not be started'),
    })
  })

  it('does not start two sessions of one name', async () => {
    const client = connect()
    await begin(client, { session: 'same' })
    expect(await refused(begin(client, { session: 'same' }))).toMatchObject({
      code: 'conflict',
      message: expect.stringContaining('started already'),
    })
    expect(spawned).toHaveLength(1)
  })

  it('holds the number of open terminals to the limit, and frees a place when one is closed', async () => {
    maxTerminals = 1
    const client = connect()
    await begin(client, { session: 'first' })
    expect(await refused(begin(client))).toMatchObject({
      code: 'conflict',
      message: expect.stringContaining('too many'),
    })
    await client.bus.request('terminal.close', { session: 'first' })
    await begin(client)
  })

  it('does not count a session whose program has ended against the limit', async () => {
    maxTerminals = 1
    const client = connect()
    await begin(client)
    ptys[0]?.end(0)
    await begin(client)
  })
})

describe('a session that is held by the host', () => {
  it('keeps running when the connection drops, and a new connection attaches to it', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    first.close()
    await sleep(20)
    expect(ptys[0]?.killed).toBe(false)

    const second = connect()
    const attached = await second.bus.request('terminal.attach', {
      session: 'main',
      cols: 90,
      rows: 20,
    })
    expect(attached).toMatchObject({ session: 'main', kind: 'Claude', exited: null })
    expect(ptys[0]?.resized).toEqual([[90, 20]])
    expect((await second.bus.request('terminal.list', {})).sessions).toHaveLength(1)
  })

  it('leaves out the scrollback of a screen too large for one message', async () => {
    const first = connect()
    await begin(first, { session: 'main', cols: 1000, rows: 4 })
    // Each character in a colour of its own: about 10 bytes a cell, over 1 MB with the scrollback.
    const line = Array.from({ length: 1000 }, (_, i) => `\x1b[3${i % 8}mx`).join('')
    for (let n = 0; n < 104; n++) ptys[0]?.print(`${n === 0 ? '' : '\r\n'}${line}`)
    ptys[0]?.print('\r\n\x1b[0mlast')
    first.close()

    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 1000, rows: 4 })
    await until(() => second.watch('main').length > 0)
    const [snapshot] = second.watch('main')
    const data = (snapshot as { data: string }).data
    expect(data).toContain('last')
    expect(Buffer.byteLength(JSON.stringify(data))).toBeLessThanOrEqual(512 * 1024)
  })

  it('gives the screen as the program drew it when a client attaches, then what it prints', async () => {
    const first = connect()
    await begin(first, { session: 'main', cols: 20, rows: 4 })
    ptys[0]?.print('one\r\ntwo\r\n\x1b[31mred\x1b[0m')
    first.close()

    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 20, rows: 4 })
    await until(() => second.watch('main').length > 0)
    const [snapshot] = second.watch('main')
    expect(snapshot).toMatchObject({ type: 'snapshot' })
    expect((snapshot as { data: string }).data).toContain('one\r\ntwo\r\n')
    expect((snapshot as { data: string }).data).toContain('\x1b[31mred')

    ptys[0]?.print('!')
    await until(() => second.watch('main').length > 1)
    expect(second.watch('main')[1]).toEqual({ type: 'output', data: '!' })
  })

  it('counts two cells for an emoji, as the programs that draw it do', async () => {
    const first = connect()
    await begin(first, { session: 'main', cols: 20, rows: 4 })
    // A letter written into the second cell erases a character two cells wide.
    ptys[0]?.print('\u{1F680}\x1b[2GZ|')
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 20, rows: 4 })
    await until(() => second.watch('main').length > 0)
    const data = (second.watch('main')[0] as { data: string }).data
    expect(data).toContain('Z|')
    expect(data).not.toContain('\u{1F680}')
  })

  it('keeps a screen drawn on the alternate screen, which a harness draws on', async () => {
    const first = connect()
    await begin(first, { session: 'main', cols: 20, rows: 4 })
    ptys[0]?.print('\x1b[?1049h\x1b[2J\x1b[HALT SCREEN')
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 20, rows: 4 })
    await until(() => second.watch('main').length > 0)
    const data = (second.watch('main')[0] as { data: string }).data
    expect(data).toContain('\x1b[?1049h')
    expect(data).toContain('ALT SCREEN')
  })

  it('keeps 100 lines above the screen and no more', async () => {
    const first = connect()
    await begin(first, { session: 'main', cols: 20, rows: 4 })
    for (let line = 1; line <= 300; line++) ptys[0]?.print(`line ${line}\r\n`)
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 20, rows: 4 })
    await until(() => second.watch('main').length > 0)
    const data = (second.watch('main')[0] as { data: string }).data
    expect(data).toContain('line 300')
    expect(data).toContain('line 200')
    expect(data).not.toContain('line 190\r')
    expect(data).not.toContain('line 1\r')
  })

  it('sends an ended session its exit after the screen', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    ptys[0]?.print('bye')
    ptys[0]?.end(5)
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })
    await until(() => second.watch('main').length >= 2)
    expect(second.watch('main').map((m) => m.type)).toEqual(['snapshot', 'exit'])
    // There is no program to resize.
    expect(ptys[0]?.resized).toEqual([])
  })

  it('belongs to the user who started it, and only that user can attach, type, close or list it', async () => {
    const owner = connect('ann')
    await begin(owner, { session: 'main' })
    const other = connect('bob')
    expect(
      await refused(other.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })),
    ).toMatchObject({ code: 'forbidden' })
    expect(await refused(other.bus.request('terminal.close', { session: 'main' }))).toMatchObject({
      code: 'forbidden',
    })
    expect((await other.bus.request('terminal.list', {})).sessions).toEqual([])
    other.bus.stream('main', { type: 'input', data: 'rm -rf /\r' })
    await sleep(30)
    expect(ptys[0]?.written).toEqual([])
    expect((await owner.bus.request('terminal.list', {})).sessions).toHaveLength(1)
  })

  it('does not take typing from a connection that is not attached to it', async () => {
    const owner = connect()
    await begin(owner, { session: 'main' })
    owner.close()
    const second = connect()
    second.bus.stream('main', { type: 'input', data: 'x' })
    await sleep(30)
    expect(ptys[0]?.written).toEqual([])
    await second.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })
    second.bus.stream('main', { type: 'input', data: 'y' })
    await until(() => ptys[0]?.written.length === 1)
    expect(ptys[0]?.written).toEqual(['y'])
  })

  it('says it is not there for a session that is not', async () => {
    const client = connect()
    expect(
      await refused(client.bus.request('terminal.attach', { session: 'nope', cols: 80, rows: 24 })),
    ).toMatchObject({ code: 'not_found' })
  })

  it('ends with its tab: the program is killed, the conversation is no longer followed', async () => {
    const client = connect()
    await begin(client, { session: 'main' })
    await client.bus.request('terminal.close', { session: 'main' })
    expect(ptys[0]?.killed).toBe(true)
    expect(watchers[0]?.stopped).toBe(true)
    expect(
      await refused(client.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })),
    ).toMatchObject({ code: 'not_found' })
  })

  it('ends after twelve hours with no client attached, and not while one is', async () => {
    const client = connect()
    await begin(client, { session: 'main' })
    // A client is attached: nothing is waiting to end it.
    expect(expiries).toEqual([])
    client.close()
    await sleep(20)
    expect(expiries).toHaveLength(1)
    expect(expiries[0]?.ms).toBe(DETACHED_TTL_MS)
    expect(DETACHED_TTL_MS).toBe(12 * 3600 * 1000)

    // Attaching again withdraws it, and detaching sets it again.
    const second = connect()
    await second.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })
    expect(expiries[0]?.cancelled).toBe(true)
    second.close()
    await sleep(20)
    expect(expiries).toHaveLength(2)
    expect(ptys[0]?.killed).toBe(false)

    expiries[1]?.action()
    expect(ptys[0]?.killed).toBe(true)
    const third = connect()
    expect(
      await refused(third.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })),
    ).toMatchObject({ code: 'not_found' })
  })

  it('stays attached while another client of the same session is', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    const second = connect()
    await second.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })
    first.close()
    await sleep(20)
    expect(expiries).toEqual([])
  })
})

describe('following the conversation of a harness', () => {
  async function startKind(kind: Start['kind'], client = connect()) {
    await begin(client, { kind, session: `k-${kind}-${++counter}` })
    return client
  }

  it('gives a Claude tab a session of its own and follows its file', async () => {
    const client = connect()
    await begin(client, { session: 'main' })
    const args = spawned[0]?.args ?? []
    expect(args.slice(0, 1)).toEqual(['--injected'])
    expect(args[1]).toBe('--session-id')
    const id = args[2] ?? ''
    expect(id).toMatch(/^[0-9a-f-]{36}$/)
    expect(watchers[0]?.registered).toEqual([
      [id, expect.objectContaining({ harness: 'claude', sessionId: id, cwd: dir })],
    ])

    // What the watcher finds goes to the page.
    watchEvents[0]?.onSource({ id, harness: 'Claude', cwd: dir })
    watchEvents[0]?.onLines(id, ['{"a":1}', '{"b":2}'])
    await until(() => client.watch('main').length >= 2)
    expect(client.watch('main')).toEqual([
      { type: 'transcript-source', id, harness: 'Claude', cwd: dir, first: 0, next: 0 },
      { type: 'transcript', id, lines: ['{"a":1}', '{"b":2}'], from: 0 },
    ])
  })

  it('names the conversation to a client that attaches later and pages its lines', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    const id = spawned[0]?.args[2] ?? ''
    watchEvents[0]?.onSource({ id, harness: 'Claude', cwd: dir })
    watchEvents[0]?.onLines(id, ['{"a":1}'])
    watchEvents[0]?.onLines(id, ['{"b":2}'])
    first.close()
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', {
      session: 'main',
      cols: 80,
      rows: 24,
      pages: true,
    })
    await until(() => second.watch('main').length >= 2)
    // No lines come with the attach of a paging client: only what is kept of them.
    expect(second.watch('main').map((m) => m.type)).toEqual(['snapshot', 'transcript-source'])
    expect(second.watch('main')[1]).toMatchObject({ first: 0, next: 2 })

    second.bus.stream('main', { type: 'transcript-page', id })
    second.bus.stream('main', { type: 'transcript-page', id, after: 1 })
    second.bus.stream('main', { type: 'transcript-page', id: 'unknown' })
    await until(() => second.watch('main').length >= 5)
    expect(second.watch('main').slice(2)).toEqual([
      { type: 'transcript-page', id, lines: ['{"a":1}', '{"b":2}'], from: 0, first: 0, next: 2 },
      { type: 'transcript-page', id, lines: ['{"b":2}'], from: 1, first: 0, next: 2 },
      { type: 'transcript-page', id: 'unknown', lines: [], from: 0, first: 0, next: 0 },
    ])

    // Lines that follow are numbered on from there.
    watchEvents[0]?.onLines(id, ['{"c":3}'])
    await until(() => second.watch('main').length >= 6)
    expect(second.watch('main')[5]).toEqual({ type: 'transcript', id, lines: ['{"c":3}'], from: 2 })
  })

  it('sends the kept lines on attach to a client that does not page', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    const id = spawned[0]?.args[2] ?? ''
    watchEvents[0]?.onSource({ id, harness: 'Claude', cwd: dir })
    watchEvents[0]?.onLines(id, ['{"a":1}', '{"b":2}'])
    first.close()
    const second = connect()
    second.watch('main')
    await second.bus.request('terminal.attach', { session: 'main', cols: 80, rows: 24 })
    await until(() => second.watch('main').length >= 3)
    expect(second.watch('main').map((m) => m.type)).toEqual([
      'snapshot',
      'transcript-source',
      'transcript',
    ])
    expect(second.watch('main')[2]).toEqual({
      type: 'transcript',
      id,
      lines: ['{"a":1}', '{"b":2}'],
      from: 0,
    })
  })

  it('answers no page to a client that is not attached', async () => {
    const first = connect()
    await begin(first, { session: 'main' })
    const id = spawned[0]?.args[2] ?? ''
    watchEvents[0]?.onLines(id, ['{"a":1}'])
    const other = connect()
    other.watch('main')
    other.bus.stream('main', { type: 'transcript-page', id })
    await sleep(20)
    expect(other.watch('main')).toEqual([])
  })

  it('notes a Codex tab by where it started and where it keeps its sessions', async () => {
    await startKind('Codex')
    const [registration] = watchers[0]?.registered ?? []
    expect(registration?.[1]).toMatchObject({ harness: 'codex', cwd: dir })
    expect(spawned[0]?.args).toEqual(['--injected'])
  })

  it('gives an OpenCode tab a session id of its own and follows that session', async () => {
    await startKind('Opencode')
    const args = spawned[0]?.args ?? []
    expect(args.slice(0, 1)).toEqual(['--injected'])
    expect(args[1]).toBe('--session')
    const id = args[2] ?? ''
    expect(id).toMatch(/^ses_[0-9a-f]{20}$/)
    expect(watchers[0]?.registered).toEqual([
      [id, expect.objectContaining({ harness: 'opencode', sessionId: id, cwd: dir })],
    ])
  })

  it('gives a shell the folder its commands note runs in, and follows nothing itself', async () => {
    await startKind('Shell')
    expect(watchers[0]?.registered).toEqual([])
    const shell = spawned[0]
    expect(shell?.args).toEqual(['--injected'])
    expect(shell?.env.SYNAPSE_SESSIONS_DIR).toBe(watchDirs[0])
    expect(watchDirs[0]?.startsWith(join(dir, 'sessions') + '/')).toBe(true)
    // Each terminal has a folder of its own.
    await startKind('Shell')
    expect(watchDirs[0]).not.toBe(watchDirs[1])
  })
})

describe('shutting down', () => {
  it('ends every session with SIGTERM first', async () => {
    const client = connect()
    await begin(client, { session: 'one' })
    await begin(client, { session: 'two' })

    await sessions.shutdown(2000)
    expect(ptys.map((pty) => pty.signals)).toEqual([['terminate'], ['terminate']])
    expect(sessions.list('local')).toEqual([])
  })

  it('kills a session that ignores SIGTERM when the grace runs out', async () => {
    const client = connect()
    await begin(client, { session: 'stubborn' })
    ptys[0]?.ignoreTerminate()

    const started = Date.now()
    await sessions.shutdown(200)
    expect(Date.now() - started).toBeLessThan(1000)
    expect(ptys[0]?.signals).toEqual(['terminate', 'kill'])
    expect(sessions.list('local')).toEqual([])
  })

  it('sends nothing to a session whose program has ended', async () => {
    const client = connect()
    await begin(client, { session: 'done' })
    ptys[0]?.end(0)

    await sessions.shutdown(2000)
    expect(ptys[0]?.signals).toEqual([])
    expect(ptys[0]?.killed).toBe(false)
    expect(sessions.list('local')).toEqual([])
  })
})

describe('a program in a real pseudo terminal', () => {
  it('can be resized after it ended, which does nothing', async () => {
    const pty = spawnPty(process.execPath, ['--version'], {
      cwd: tmpdir(),
      env: { ...process.env, TERM: 'xterm-256color' } as Record<string, string>,
      cols: 80,
      rows: 24,
    })
    await new Promise<void>((ended) => pty.onExit(() => ended()))
    expect(() => pty.resize(100, 30)).not.toThrow()
  })
})

describe('the wrapper of synapse-pipeline', () => {
  // The plans of the programs themselves, with a stand-in for `synapse-wrap` on the `PATH` they look
  // in.
  beforeEach(async () => {
    const bin = join(dir, 'bin')
    await mkdir(bin, { recursive: true })
    const program = join(bin, process.platform === 'win32' ? 'synapse-wrap.exe' : 'synapse-wrap')
    await writeFile(program, '')
    await chmod(program, 0o755)
    realPlan = defaultPlan({
      env: { PATH: bin, SHELL: '/bin/bash', XDG_DATA_HOME: join(dir, 'data') },
      home: dir,
    })
  })

  const injected = () => join(dir, 'data', 'synapse-desktop', 'injected')
  const name = process.platform === 'win32' ? 'synapse-pipeline.exe' : 'synapse-pipeline'

  // The folders of a session's `PATH` that have a `synapse-pipeline` of the app, with their places.
  async function wrappersOnPath(env: Record<string, string>): Promise<[string, number][]> {
    const found: [string, number][] = []
    for (const [at, folder] of (env.PATH ?? '').split(delimiter).entries()) {
      if (await lstat(join(folder, name)).catch(() => null)) found.push([folder, at])
    }
    return found
  }

  it('is first on the PATH of shell and harness tabs, and the harness is not wrapped', async () => {
    const client = connect()
    const folder = join(injected(), 'pipeline-shim')
    const starts: Partial<Start>[] = [
      { kind: 'Claude' },
      { kind: 'Codex' },
      { kind: 'Opencode' },
      { kind: 'Claude', resume: 'abc' },
    ]
    for (const [index, start] of starts.entries()) {
      await begin(client, start)
      const session = spawned[index]
      if (session === undefined) throw new Error('not started')
      const command = String(start.kind).toLowerCase()
      // By its plain name, found on a `PATH` that has no wrapper of it.
      expect(session.file).toBe(command)
      expect(await wrappersOnPath(session.env)).toEqual([[folder, 0]])
      await expect(lstat(join(folder, command))).rejects.toThrow()
      expect(session.env.SYNAPSE_SHIM_DIR).toBe(folder)
      expect(session.env.SYNAPSE_DESKTOP_AGENT).toBe('1')
      // The rest of the `PATH` is still there.
      expect(session.env.PATH?.split(delimiter)).toContain('/usr/bin')
    }
    await begin(client, { kind: 'Shell' })
    const shell = spawned[4]?.env ?? {}
    expect(await wrappersOnPath(shell)).toEqual([[join(injected(), 'shims'), 0]])
    expect(shell.SYNAPSE_DESKTOP_AGENT).toBeUndefined()
  })

  it('is not given to interactive-run and attach terminals, nor is the agent mark', async () => {
    const client = connect()
    await begin(client, { kind: 'Pipeline', pipeline: 'Dev' } as Partial<Start>)
    await begin(client, { kind: 'Attach', executionId: 'exec-1' } as Partial<Start>)
    expect(spawned).toHaveLength(2)
    for (const { env } of spawned) {
      expect(await wrappersOnPath(env)).toEqual([])
      expect(env.SYNAPSE_DESKTOP_AGENT).toBeUndefined()
      expect(env.SYNAPSE_SHIM_DIR).toBeUndefined()
    }
  })
})
