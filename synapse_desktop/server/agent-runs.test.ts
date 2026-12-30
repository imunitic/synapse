import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { createServer, request, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { Bus } from '../shared/bus.ts'
import { serve } from '../shared/dispatch.ts'
import { linkPair } from '../shared/link.ts'
import type { TerminalHostStream, TerminalInfo } from '../shared/terminal.ts'
import { agentRunsEnvironment, handleAgentRuns, rawMember } from './agent-runs.ts'
import type { Context } from './calls.ts'
import { createTopics } from './topics.ts'
import { terminalHandlers, terminalStream } from './terminal-bus.ts'
import { createSessions, DETACHED_TTL_MS, type Sessions, type Sink } from './terminal-sessions.ts'
import type { Pty } from './terminal.ts'

class FakePty implements Pty {
  private data: ((d: string) => void) | null = null
  private exit: ((e: { exitCode: number }) => void) | null = null
  onData(listener: (d: string) => void) {
    this.data = listener
  }
  onExit(listener: (e: { exitCode: number }) => void) {
    this.exit = listener
  }
  write() {}
  resize() {}
  kill() {
    // As a program ended by SIGHUP: the pty gives 0.
    this.end(0)
  }
  signal() {
    this.end(143)
  }
  print(d: string) {
    this.data?.(d)
  }
  end(code: number) {
    this.exit?.({ exitCode: code })
  }
}

interface Spawned {
  file: string
  args: string[]
  cwd: string
  env: Record<string, string>
  pty: FakePty
}

let dir: string
let workDir: string
let spawned: Spawned[]
let sessions: Sessions
let maxTerminals: number
let failSpawn: boolean
let expiries: { ms: number; action: () => void; cancelled: boolean }[]
let announced: TerminalInfo[]
let server: Server
let url: string

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-agent-runs-'))
  workDir = join(dir, 'work')
  spawned = []
  maxTerminals = 8
  failSpawn = false
  expiries = []
  announced = []
  const configFile = join(dir, 'config.json')
  await writeFile(
    configFile,
    JSON.stringify({
      workDir,
      definitionPaths: [],
      defaultHarness: null,
      env: { FROM_APP: 'yes' },
      recentVaults: [],
    }),
  )
  const environment = {
    env: {
      PATH: '/usr/bin',
      SYNAPSE_DESKTOP_AGENT: '1',
      SYNAPSE_DESKTOP_RUNS: 'http://outer',
      SYNAPSE_DESKTOP_RUNS_TOKEN: 'outer',
    },
    home: dir,
  }
  sessions = createSessions({
    environment,
    configFile,
    spawn: (file, args, options) => {
      if (failSpawn) throw new Error('no such program')
      const pty = new FakePty()
      spawned.push({ file, args, cwd: options.cwd, env: options.env, pty })
      return pty
    },
    plan: (kind) =>
      Promise.resolve({
        command: kind === 'Pipeline' ? 'synapse-pipeline' : 'sh',
        args: [],
        env: {},
        loaded: false,
        note: '',
      }),
    get maxTerminals() {
      return maxTerminals
    },
    sessionsRoot: join(dir, 'sessions'),
    loginEnvironment: () => Promise.resolve({ SYNAPSE_PIPELINE_WORK_DIR: '/elsewhere' }),
    tabEnvironment: agentRunsEnvironment('127.0.0.1', 7, 'tab-token'),
    watch: () => ({ poll: () => Promise.resolve(), register() {}, stop() {} }),
    schedule: (action, ms) => {
      const entry = { ms, action, cancelled: false }
      expiries.push(entry)
      return () => {
        entry.cancelled = true
      }
    },
  })
  createTopics({ context: {} as Context, sessions })('terminals', undefined, (info) =>
    announced.push(info as TerminalInfo),
  )
  server = createServer((req, res) => {
    const deps = { sessions, owner: 'local', token: 'secret', environment, configFile }
    if (handleAgentRuns(req, res, deps)) return
    res.writeHead(404)
    res.end()
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  url = `http://127.0.0.1:${(server.address() as AddressInfo).port}/agent-runs`
})

afterEach(async () => {
  server.closeAllConnections()
  server.close()
  await sessions.shutdown(0)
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

const post = (body: unknown, token = 'secret') =>
  fetch(url, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}` },
    body: JSON.stringify(body),
  })

const RUN = ['run', 'Sample', '--interactive']

// Posts a run and waits until its program is started. The headers are there by then.
async function begin(args: string[] = RUN, more: { input?: string } = {}) {
  const count = spawned.length
  const response = await post({ args, cwd: dir, ...more })
  expect(response.status).toBe(200)
  expect(spawned).toHaveLength(count + 1)
  const run = spawned[count] as Spawned
  const id = run.args[run.args.indexOf(args.includes('--continue') ? '--continue' : '--id') + 1]!
  return { response, run, id }
}

async function record(
  id: string,
  status: string,
  rest: { result?: string; failure?: object } = {},
) {
  const folder = join(workDir, 'pipelines', id)
  await mkdir(folder, { recursive: true })
  await writeFile(
    join(folder, 'execution.json'),
    `{"id":"${id}","pipeline":"Recorded","status":"${status}","state":{` +
      `"initial_input":{"previous_output":0},"previous_output":${rest.result ?? 'null'},` +
      `"failure":${JSON.stringify(rest.failure ?? null)}}}`,
  )
}

const RESULT = '{"outcome":"Done","summary":"a } \\" , b","data":{"ratio":1.0,"list":[1,2]}}'

describe('an agent run', () => {
  it('runs in a terminal of its own with the arguments, an id and the dialog environment', async () => {
    const { response, run, id } = await begin()
    expect(run.file).toBe('synapse-pipeline')
    expect(id).toMatch(/^exec-[0-9a-f]{8}$/)
    expect(run.args).toEqual([...RUN, '--id', id])
    expect(run.cwd).toBe(dir)
    expect(run.env.FROM_APP).toBe('yes')
    expect(run.env.SYNAPSE_PIPELINE_WORK_DIR).toBe(workDir)
    for (const name of [
      'SYNAPSE_DESKTOP_AGENT',
      'SYNAPSE_DESKTOP_RUNS',
      'SYNAPSE_DESKTOP_RUNS_TOKEN',
    ]) {
      expect(run.env).not.toHaveProperty(name)
    }
    await record(id, 'completed', { result: RESULT })
    run.pty.end(0)
    expect(await response.json()).toEqual({ code: 0, stdout: `${RESULT}\n`, stderr: '' })
  })

  it('keeps an id that was given', async () => {
    const { run, id } = await begin([...RUN, '--id', 'mine'])
    expect(id).toBe('mine')
    expect(run.args).toEqual([...RUN, '--id', 'mine'])
  })

  it.each(['--input', '--data'])('writes what came on standard input for %s -', async (option) => {
    const { run } = await begin([...RUN, option, '-', '--name', '-'], { input: '{"a": 1}' })
    const file = run.args[run.args.indexOf(option) + 1]!
    expect(file).not.toBe('-')
    expect(await readFile(file, 'utf8')).toBe('{"a": 1}')
    expect(run.args[run.args.indexOf('--name') + 1]).toBe('-')
  })

  it('gives the failure line of a failed run', async () => {
    const { response, run, id } = await begin()
    const failure = { kind: 'quota_exhausted', step: 'Fix', message: 'used up', reset: '5pm' }
    await record(id, 'failed', { failure })
    run.pty.end(1)
    expect(await response.json()).toEqual({
      code: 1,
      stdout: '',
      stderr: 'error: step Fix failed: quota_exhausted: used up (resets at 5pm)\n',
    })
  })

  it('gives what the terminal showed when the command made no record', async () => {
    const { response, run } = await begin(['run', 'Absent', '--interactive'])
    run.pty.print('error: there is no pipeline named Absent\r\n')
    run.pty.end(2)
    expect(await response.json()).toEqual({
      code: 2,
      stdout: '',
      stderr: 'error: there is no pipeline named Absent\n',
    })
  })

  it('does not give the record of another run for an id that was taken', async () => {
    await record('taken', 'completed', { result: RESULT })
    const { response, run } = await begin([...RUN, '--id', 'taken'])
    run.pty.print('error: execution taken already exists\r\n')
    run.pty.end(1)
    expect(await response.json()).toMatchObject({
      stdout: '',
      stderr: 'error: execution taken already exists\n',
    })
  })

  it('tells a continued run that went on from one that was refused', async () => {
    const failure = { kind: 'execution_error', step: 'Fix', message: 'before' }
    await record('held', 'failed', { failure })
    const events = join(workDir, 'pipelines', 'held', 'events.jsonl')
    await writeFile(events, '{"kind":"run.continued"}\n')
    const args = ['run', '--continue', 'held', '--interactive']

    const refused = await begin(args)
    expect(refused.run.args).toEqual(args)
    refused.run.pty.print('error: refused\r\n')
    refused.run.pty.end(1)
    expect(await refused.response.json()).toMatchObject({ stderr: 'error: refused\n' })

    const went = await begin(args)
    await writeFile(events, '{"kind":"run.continued"}\n{"kind":"run.continued"}\n')
    went.run.pty.end(1)
    expect(await went.response.json()).toMatchObject({
      stderr: 'error: step Fix failed: execution_error: before\n',
    })
    expect(announced.at(-1)).toMatchObject({ pipeline: 'Recorded', executionId: 'held' })
  })

  it('does not exit with 0 for a run that did not complete', async () => {
    const { response, run, id } = await begin()
    await record(id, 'running')
    sessions.close(announced[0]!.session, 'local')
    expect(run.args).toContain(id)
    expect(await response.json()).toEqual({
      code: 1,
      stdout: '',
      stderr: `error: run ${id} ended before it finished\n`,
    })
  })

  it('leaves the run going when the caller goes away', async () => {
    const body = JSON.stringify({ args: RUN, cwd: dir })
    const caller = request(url, { method: 'POST', headers: { authorization: 'Bearer secret' } })
    caller.on('error', () => undefined)
    caller.end(body)
    await until(() => spawned.length === 1)
    caller.destroy()
    await sleep(30)
    expect(sessions.list('local')).toMatchObject([{ exited: null }])
    spawned[0]!.pty.end(0)
    await sleep(30)
    expect(sessions.list('local')).toMatchObject([{ exited: 0 }])
  })
})

describe('the session of an agent run', () => {
  it('is announced and listed with its pipeline and execution id', async () => {
    const { id } = await begin()
    const info = {
      kind: 'Pipeline',
      pipeline: 'Sample',
      executionId: id,
      title: 'Sample',
      cwd: dir,
    }
    expect(announced).toMatchObject([info])
    expect(sessions.list('local')).toMatchObject([info])
  })

  it('expires when no page holds it, and not while one is attached', async () => {
    const { run } = await begin()
    const session = announced[0]!.session
    expect(expiries).toMatchObject([{ ms: DETACHED_TTL_MS, cancelled: false }])

    const { client, host } = linkPair()
    const seen: TerminalHostStream[] = []
    let connection: ReturnType<typeof serve> | null = null
    const sink: Sink = { send: (to, message) => connection?.stream(to, message) }
    connection = serve(host, {
      handlers: terminalHandlers(sessions, 'local', sink),
      capabilities: { host: 'node', shell: true, installActions: false },
      onStream: terminalStream(sessions, 'local', sink),
    })
    const bus = new Bus(client)
    bus.onStream(session, (data) => seen.push(data as TerminalHostStream))
    run.pty.print('asking')
    await bus.request('terminal.attach', { session, cols: 80, rows: 24 })
    await until(() => seen.length > 0)
    expect(expiries[0]!.cancelled).toBe(true)
    expect(seen[0]).toMatchObject({ type: 'snapshot', data: expect.stringContaining('asking') })

    sessions.detachAll(sink)
    expiries.at(-1)!.action()
    expect(sessions.list('local')).toEqual([])
    connection.close()
  })
})

describe('a tab', () => {
  const start = async (kind: 'Shell' | 'Pipeline') => {
    await sessions.start(
      {
        session: kind,
        title: kind,
        kind,
        cwd: dir,
        cols: 80,
        rows: 24,
        ...(kind === 'Pipeline' ? { pipeline: 'Sample' } : {}),
      },
      'local',
      { send() {} },
    )
    return spawned.at(-1)!.env
  }

  it('is told where its runs go, a run terminal is not', async () => {
    expect(await start('Shell')).toMatchObject({
      SYNAPSE_DESKTOP_RUNS: 'http://127.0.0.1:7/agent-runs',
      SYNAPSE_DESKTOP_RUNS_TOKEN: 'tab-token',
    })
    const run = await start('Pipeline')
    expect(run).not.toHaveProperty('SYNAPSE_DESKTOP_RUNS')
    expect(run).not.toHaveProperty('SYNAPSE_DESKTOP_RUNS_TOKEN')
  })
})

describe('a refusal', () => {
  it.each([
    ['another command', { args: ['list'], cwd: '/' }],
    ['a run without --interactive', { args: ['run', 'Sample'], cwd: '/' }],
    ['--interactive as a value', { args: ['run', 'Sample', '--name', '--interactive'], cwd: '/' }],
    ['an id that is a path', { args: [...RUN, '--id', '../x'], cwd: '/' }],
    ['a relative folder', { args: RUN, cwd: 'here' }],
    ['a folder that is not there', { args: RUN, cwd: '/not/there' }],
    ['no arguments', { cwd: '/' }],
  ])('is 400 for %s', async (_what, body) => {
    const response = await post(body)
    expect(response.status).toBe(400)
    expect(await response.json()).toHaveProperty('error')
    expect(spawned).toEqual([])
  })

  it('is 401 for a wrong token', async () => {
    expect((await post({ args: RUN, cwd: dir }, 'tab')).status).toBe(401)
    expect(spawned).toEqual([])
  })

  it('is 409 when too many terminals are open or the program cannot start', async () => {
    maxTerminals = 0
    const response = await post({ args: RUN, cwd: dir })
    expect(response.status).toBe(409)
    expect(await response.json()).toEqual({ error: 'too many terminals are open' })
    maxTerminals = 8
    failSpawn = true
    expect((await post({ args: RUN, cwd: dir })).status).toBe(409)
    expect(announced).toEqual([])
  })
})

describe('a member of a record', () => {
  it('is its text as written', () => {
    const json = '{"a":{"b":1},"s":"b\\":","b": 1.50 ,"c":[{"b":2}]}'
    expect(rawMember(json, 'b')).toBe('1.50')
    expect(rawMember(json, 'c')).toBe('[{"b":2}]')
    expect(rawMember(json, 'z')).toBeNull()
  })
})
