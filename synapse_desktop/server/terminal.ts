// What starting a terminal takes: where it runs, the program the plan gives and the arguments each
// harness is started with. The sessions that hold what it starts are in terminal-sessions.ts.

import { spawn } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { mkdir, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { delimiter, isAbsolute, join } from 'node:path'
import * as nodePty from '@lydell/node-pty'
import { HostError } from '../shared/dispatch.ts'
import type { TerminalStartParams } from '../shared/terminal.ts'
import type { TerminalKind } from '../shared/transport.ts'
import { cliEnvironment } from './cli.ts'
import { selectionArgs } from '../shared/selection.ts'
import { askLoginShell, harnessEnvironment } from './doctor.ts'
import { expandHome } from './home.ts'
import { loadConfig } from './config-store.ts'
import { planHarnessTab, planShell, type InjectDeps, type SessionPlan } from './inject.ts'
import type { Environment } from './roots.ts'
import type { Watcher, watchTranscripts } from './transcripts.ts'
import { isDirectory } from './fs-checks.ts'

// How a program is asked to end: gently, or at once.
export type EndSignal = 'terminate' | 'kill'

// A program running in a pseudo terminal.
export interface Pty {
  onData(listener: (data: string) => void): void
  onExit(listener: (exit: { exitCode: number }) => void): void
  write(data: string): void
  resize(cols: number, rows: number): void
  kill(): void
  // Sends SIGHUP or SIGKILL to the program's process group; on Windows ends its process tree.
  signal(kind: EndSignal): void
}

// Starts a program in a pseudo terminal.
export type SpawnPty = (
  file: string,
  args: string[],
  options: { cwd: string; env: Record<string, string>; cols: number; rows: number },
) => Pty

// The program leads its own session and process group in its pty, so the group is everything it
// started that did not leave it. A shell's background jobs do leave it, each into a group of its
// own, so ending one sends SIGHUP, as closing a terminal window does: the shell passes it on to its
// jobs before it exits. A SIGTERM right after it would end bash before it does.
function signalGroup(pid: number, kind: EndSignal): void {
  if (process.platform === 'win32') {
    spawn('taskkill', ['/pid', String(pid), '/T', '/F'], { stdio: 'ignore' })
    return
  }
  const name = kind === 'terminate' ? 'SIGHUP' : 'SIGKILL'
  try {
    process.kill(-pid, name)
  } catch {
    try {
      process.kill(pid, name)
    } catch {
      // It has ended already.
    }
  }
}

// Starts it with `node-pty`.
export const spawnPty: SpawnPty = (file, args, options) => {
  const pty = nodePty.spawn(file, args, { name: 'xterm-256color', ...options })
  return {
    onData: (listener) => {
      pty.onData(listener)
    },
    onExit: (listener) => {
      pty.onExit(listener)
    },
    write: (data) => {
      pty.write(data)
    },
    resize: (cols, rows) => {
      try {
        pty.resize(cols, rows)
      } catch {
        // It has ended already, and its exit is not known yet.
      }
    },
    kill: () => {
      pty.kill()
    },
    signal: (kind) => {
      signalGroup(pty.pid, kind)
    },
  }
}

// What starting a terminal needs.
export interface TerminalDeps {
  environment: Environment
  configFile: string
  spawn: SpawnPty
  // How the harness is started for a session.
  plan: (kind: TerminalKind) => Promise<SessionPlan>
  maxTerminals: number
  // Where the registrations of the runs in a terminal are kept, a folder for each.
  sessionsRoot: string
  // Follows the conversations of the harnesses started in a terminal.
  watch?: typeof watchTranscripts
  // The environment of the user's login shell, read for each harness that is started, so
  // that what the user's start-up files export reaches it; the real one asks the shell.
  loginEnvironment?: () => Promise<Record<string, string> | null>
  // What every terminal gets on top, such as where `synapse-open` sends a link to the page.
  terminalEnvironment?: Record<string, string>
  // What only shell and harness tabs get on top, such as where an agent's run is handed to.
  tabEnvironment?: Record<string, string>
}

// Where the app keeps what it makes for the harnesses it injects Synapse into.
export function injectedDir(environment: Environment): string {
  const base = environment.env.XDG_DATA_HOME
    ? environment.env.XDG_DATA_HOME
    : join(environment.home, '.local', 'share')
  return join(base, 'synapse-desktop', 'injected')
}

// Where the registrations of the runs in the terminals are kept.
export function sessionsRoot(environment: Environment): string {
  return join(injectedDir(environment), '..', 'sessions')
}

// An interactive run is `synapse-pipeline` itself, whose harnesses use the terminal it is given.
function planPipeline(): SessionPlan {
  return { command: 'synapse-pipeline', args: [], env: {}, loaded: false, note: '' }
}

// What the plans of the harnesses are made from.
export function injectDeps(environment: Environment): InjectDeps {
  return {
    env: environment.env,
    home: environment.home || homedir(),
    dataDir: injectedDir(environment),
  }
}

// How each kind of terminal is started, with the bundled Synapse put in.
export function defaultPlan(environment: Environment): TerminalDeps['plan'] {
  return (kind) => {
    const deps = injectDeps(environment)
    if (kind === 'Pipeline') return Promise.resolve(planPipeline())
    return kind === 'Shell' ? planShell(deps) : planHarnessTab(kind, deps)
  }
}

// What a harness sets for the programs it starts, which tells one of them that it
// is inside another session, and how to reach that session. A terminal of the app
// is a session of its own, so it does not have them.
// The page's token gives the whole bus; a program in a terminal must not get it. The links token,
// which only sends a link, is given instead.
const OF_THE_PAGE = ['SYNAPSE_DESKTOP_TOKEN']

const OF_ANOTHER_SESSION = [
  'CLAUDECODE',
  'CLAUDE_CODE_CHILD_SESSION',
  'CLAUDE_CODE_SESSION_ID',
  'CLAUDE_CODE_SESSION_ATTENDED',
  'CLAUDE_CODE_MESSAGING_SOCKET',
  'CLAUDE_CODE_MESSAGING_TOKEN',
  'CLAUDE_CODE_ENTRYPOINT',
  'CLAUDE_CODE_EXECPATH',
  'CLAUDE_PID',
  // Set by the app for its harness tabs only; a host started by an agent has it too.
  'SYNAPSE_DESKTOP_AGENT',
  // Given by the host to its own tabs; a host started in one of another app has them too.
  'SYNAPSE_DESKTOP_RUNS',
  'SYNAPSE_DESKTOP_RUNS_TOKEN',
]

// Only strings: the environment of a process has nothing else.
function strings(env: Record<string, string | undefined>): Record<string, string> {
  return Object.fromEntries(
    Object.entries(env).filter((entry): entry is [string, string] => entry[1] !== undefined),
  )
}

// The id of an interactive run, in the form `synapse-pipeline` draws its own.
export function drawRunId(): string {
  return `exec-${randomBytes(4).toString('hex')}`
}

// An interactive run an agent asked for: the arguments of `synapse-pipeline` as it gave them, and
// what it gave on standard input.
export interface GivenRun {
  args: string[]
  input?: string | undefined
  executionId: string
}

// A refusal, with the code it is answered with.
export interface Prepared {
  pty: Pty
  cwd: string
  loaded: boolean
  note: string
  // The id of the run, for a terminal that started one.
  executionId?: string
  // Makes a harness run that this server started known, so that its conversation is followed.
  follow: ((watcher: Watcher) => void) | null
}

// Checks what a session is asked to be, and starts its program. `sessionsDir` is the folder the
// runs started in the terminal are noted in.
export async function prepare(
  message: TerminalStartParams,
  deps: TerminalDeps,
  sessionsDir: string,
  given?: GivenRun,
): Promise<Prepared> {
  const refuse = (text: string) => new HostError('bad_request', text)
  const cwd = expandHome(message.cwd ?? deps.environment.home, deps.environment.home)
  if (!isAbsolute(cwd) || !(await isDirectory(cwd))) throw refuse(`${cwd} is not a folder`)
  if (message.kind === 'Attach') {
    if (message.executionId === undefined) throw refuse('an attach terminal needs a run')
    if (
      message.pipeline !== undefined ||
      message.input !== undefined ||
      message.resume !== undefined
    ) {
      throw refuse('an attach terminal takes only the run it opens')
    }
  } else if (message.executionId !== undefined) {
    throw refuse('only an attach terminal takes a run')
  }
  if (message.kind === 'Pipeline') {
    if (message.pipeline === undefined && given === undefined)
      throw refuse('an interactive run needs a pipeline')
    if (message.resume !== undefined) {
      throw refuse('a pipeline has no session to resume')
    }
  } else if (message.pipeline !== undefined || message.input !== undefined) {
    throw refuse('only an interactive run takes a pipeline')
  }
  if (message.resume !== undefined && message.kind === 'Shell') {
    throw refuse('only a harness has a session to resume')
  }
  // `synapse-pipeline attach` opens the session of a run that waits; it is the program a run is.
  const plan = await deps.plan(message.kind === 'Attach' ? 'Pipeline' : message.kind)
  const config = await loadConfig(deps.configFile, deps.environment)
  let args = plan.args
  let follow: Prepared['follow'] = null
  // The commands of a shell note the runs they start in this folder.
  const extra: Record<string, string> =
    message.kind === 'Shell' ? { SYNAPSE_SESSIONS_DIR: sessionsDir } : {}
  if (message.kind === 'Claude') {
    // A session of a name of our own, so that its file is known before it exists; a session that
    // is resumed has its own, and its file is the one that grows.
    const id = message.resume ?? randomUUID()
    args = [...args, ...(message.resume === undefined ? ['--session-id', id] : ['--resume', id])]
    follow = (watcher) =>
      watcher.register(id, { harness: 'claude', sessionId: id, cwd, startedAt: Date.now() })
  } else if (message.kind === 'Opencode') {
    // A session of an id of our own, which OpenCode makes when there is none: its messages
    // are asked for by it.
    // The same flag continues a session that is there.
    const id = message.resume ?? `ses_${randomBytes(10).toString('hex')}`
    args = [...args, '--session', id]
    follow = (watcher) =>
      watcher.register(id, { harness: 'opencode', sessionId: id, cwd, startedAt: Date.now() })
  } else if (message.kind === 'Codex' && message.resume !== undefined) {
    args = [...args, 'resume', message.resume]
  }
  let executionId: string | undefined
  if (message.kind === 'Attach' && message.executionId !== undefined) {
    if (config.workDir === null) throw new HostError('conflict', 'no work directory is set')
    executionId = message.executionId
    args = [...args, 'attach', executionId]
  }
  if (given !== undefined) {
    if (config.workDir === null) throw new HostError('conflict', 'no work directory is set')
    executionId = given.executionId
    let runArgs = given.args
    // Standard input is the terminal's, so what the agent gave on it goes in a file.
    const fromStdin = (arg: string, at: number) =>
      arg === '-' && (given.args[at - 1] === '--input' || given.args[at - 1] === '--data')
    if (given.args.some(fromStdin)) {
      const file = join(sessionsDir, 'input.json')
      await mkdir(sessionsDir, { recursive: true })
      await writeFile(file, given.input ?? '')
      runArgs = given.args.map((arg, at) => (fromStdin(arg, at) ? file : arg))
    }
    args = [...args, ...runArgs]
  } else if (message.kind === 'Pipeline' && message.pipeline !== undefined) {
    if (config.workDir === null) throw new HostError('conflict', 'no work directory is set')
    executionId = drawRunId()
    args = [...args, 'run', message.pipeline, '--interactive', '--id', executionId]
    if (message.runName !== undefined) args = [...args, '--name', message.runName]
    args = [...args, ...selectionArgs(message.selection)]
    // The terminal is the harness's, so the input goes in a file of this connection's own.
    if (message.input !== undefined) {
      const file = join(sessionsDir, 'input.json')
      await mkdir(sessionsDir, { recursive: true })
      await writeFile(file, JSON.stringify(message.input))
      args = [...args, '--input', file]
    }
  }
  // A shell is the user's own and reads its start-up files itself; a harness is given what
  // they export.
  const base =
    message.kind === 'Shell'
      ? deps.environment.env
      : harnessEnvironment(
          await (deps.loginEnvironment ?? (() => askLoginShell(deps.environment.env)))(),
          deps.environment.env,
        )
  const env: Record<string, string> = {
    ...Object.fromEntries(
      Object.entries(strings(cliEnvironment(base, config))).filter(
        ([name]) => !OF_ANOTHER_SESSION.includes(name) && !OF_THE_PAGE.includes(name),
      ),
    ),
    ...plan.env,
    ...extra,
    ...deps.terminalEnvironment,
    ...(message.kind === 'Pipeline' || message.kind === 'Attach' ? {} : deps.tabEnvironment),
    // As a run of the dialog has it: its record is in the work directory, whatever is exported.
    ...(given === undefined || config.workDir === null
      ? {}
      : { SYNAPSE_PIPELINE_WORK_DIR: config.workDir }),
    TERM: 'xterm-256color',
  }
  // A harness is given the `PATH` of the login shell, so the folder of its wrapper is put first on
  // that one. A shell's plan has its own `PATH`.
  const wrappers = plan.env.SYNAPSE_SHIM_DIR
  if (message.kind !== 'Shell' && wrappers !== undefined) {
    // Windows takes the name in any case, and spells it `Path`.
    const name =
      (process.platform === 'win32'
        ? Object.keys(env).find((key) => key.toUpperCase() === 'PATH')
        : undefined) ?? 'PATH'
    env[name] = [wrappers, env[name]].filter(Boolean).join(delimiter)
  }
  if (message.kind === 'Codex') {
    const sessionId = message.resume
    follow = (watcher) =>
      watcher.register(sessionId ?? `codex-${randomBytes(3).toString('hex')}`, {
        harness: 'codex',
        sessionId,
        cwd,
        home: env.CODEX_HOME || undefined,
        startedAt: Date.now(),
      })
  }
  let pty: Pty
  try {
    pty = deps.spawn(plan.command, args, { cwd, env, cols: message.cols, rows: message.rows })
  } catch (error) {
    throw new HostError('unavailable', `${plan.command} could not be started: ${String(error)}`)
  }
  return {
    pty,
    cwd,
    loaded: plan.loaded,
    note: plan.note,
    follow,
    ...(executionId === undefined ? {} : { executionId }),
  }
}
