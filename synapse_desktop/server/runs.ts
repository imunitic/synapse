// Starting a run, continuing one and stopping it. The server draws a new run's id
// and gives it to `synapse-pipeline run --id`, so the run is known by its id from
// the start: its record directory, named by the id, is made as the run begins.

import { spawn, spawnSync, type ChildProcess } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { readdir, readFile, rm, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import { isAbsolute, join } from 'node:path'
import type { AppConfig, RunSelection } from '../shared/transport.ts'
import { cliEnvironment } from './cli.ts'
import { selectionArgs } from '../shared/selection.ts'
import { isCardRecords } from './card-folder.ts'
import { runEnvironment } from './doctor.ts'
import { askRun, socketPath } from './run-socket.ts'
import { sendInput } from './stdin.ts'

const POLL_MS = 50
const FIND_TIMEOUT_MS = 10_000
const MAX_STDERR_BYTES = 8192

// The run to stop was not started by this app.
export class NotStartedHere extends Error {}
// A run could not be started or continued.
export class RunNotStarted extends Error {}
// The folder the run was to work in is not an absolute path, or not a directory.
export class FolderNotFound extends RunNotStarted {}
// The records folder the run was to be recorded in is not a card's records folder of the work directory.
export class RecordsRefused extends RunNotStarted {}

// An id in the form the program draws its own, so that the app's runs and the
// others look alike.
function drawId(): string {
  return `exec-${randomBytes(4).toString('hex')}`
}

async function isDirectory(path: string): Promise<boolean> {
  return (await stat(path).catch(() => null))?.isDirectory() ?? false
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

// Ends the process and everything it started. The `synapse-pipeline` that is
// on PATH after an npm install is a shim that runs the real binary as its
// child and passes no signal on, so killing the shim alone leaves the run going.
export function killTree(child: ChildProcess): void {
  if (child.pid !== undefined) killTreeOf(child.pid)
}

// The same for a process given by its id. One that is not a process group's leader, such as a
// child run in its parent's group, is ended with every process below it, read from `ps`, so that
// its agent does not go on alone. An id of 1 or less is never signalled: -1 would reach every
// process of the user, and 0 this app's own group.
function killTreeOf(pid: number): void {
  if (!Number.isInteger(pid) || pid <= 1) return
  if (process.platform === 'win32') {
    spawn('taskkill', ['/pid', String(pid), '/T', '/F'], { stdio: 'ignore' })
    return
  }
  try {
    process.kill(-pid, 'SIGTERM')
    return
  } catch {
    // Not a group's leader.
  }
  // Read before the process ends, as its children are then no longer its own.
  for (const each of [pid, ...descendantsOf(pid)]) {
    try {
      process.kill(each, 'SIGTERM')
    } catch {
      // Already gone.
    }
  }
}

// The processes below `pid`, its children and theirs, from `ps`; none when `ps` cannot be read.
function descendantsOf(pid: number): number[] {
  const listed = spawnSync('ps', ['-A', '-o', 'pid=,ppid='], { encoding: 'utf8' })
  if (listed.status !== 0 || typeof listed.stdout !== 'string') return []
  const childrenOf = new Map<number, number[]>()
  for (const line of listed.stdout.split('\n')) {
    const [child, parent] = line.trim().split(/\s+/).map(Number)
    if (child === undefined || parent === undefined) continue
    if (!Number.isInteger(child) || !Number.isInteger(parent)) continue
    childrenOf.set(parent, [...(childrenOf.get(parent) ?? []), child])
  }
  const found: number[] = []
  const queue = [pid]
  while (queue.length > 0) {
    for (const child of childrenOf.get(queue.shift() as number) ?? []) {
      if (child <= 1 || child === pid || found.includes(child)) continue
      found.push(child)
      queue.push(child)
    }
  }
  return found
}

// The process id of a child run that its record says is still going: a record
// with a `parent` object, a `pid` above 1 and the status `running`. Any other
// run, a top-level one included, has none, so it is never stopped by its
// process id.
function runningChildPid(record: string): number | null {
  try {
    const json = JSON.parse(readFileSync(join(record, 'execution.json'), 'utf8')) as {
      parent?: unknown
      pid?: unknown
      status?: unknown
    }
    const { parent, pid, status } = json
    if (parent === null || typeof parent !== 'object' || Array.isArray(parent)) return null
    if (typeof pid !== 'number' || !Number.isInteger(pid) || pid <= 1) return null
    return status === 'running' ? pid : null
  } catch {
    return null
  }
}

// The folders of the runs' records in the work directory: its own `pipelines` and the `pipelines`
// of each Home card's records folder, where a card's run and its child runs are recorded.
export async function runsFolders(workDir: string): Promise<string[]> {
  const cards = join(workDir, 'home-records')
  const names = await readdir(cards).catch(() => [])
  return [
    join(workDir, 'pipelines'),
    ...names
      .map((name) => join(cards, name))
      .filter((records) => isCardRecords(workDir, records))
      .map((records) => join(records, 'pipelines')),
  ]
}

// Stops a child run this host did not start, one another run started for a pipeline step: the
// first of `folders` (folders of runs' records) that holds its record is read, and the run is
// stopped only when the record has a parent, a process id and says it is running, and the run
// answers on its socket. A record a run left behind when it was killed can name an id the system
// has since given to another process, which is then left alone. Otherwise NotStartedHere.
export async function stopChildRun(executionId: string, folders: readonly string[]): Promise<void> {
  for (const folder of folders) {
    const pid = runningChildPid(join(folder, executionId))
    if (pid === null) continue
    const listening = await askRun(socketPath(folder, executionId, process.platform), {
      command: 'info',
    }).then(
      (answer) => answer.ok,
      () => false,
    )
    if (!listening) break
    killTreeOf(pid)
    return
  }
  throw new NotStartedHere('this run was not started by this app')
}

// What a run's record says: whether it has ended, and the execution id of the run that started it.
// A record that is missing, unreadable or still `running` has not ended.
async function recordOf(record: string): Promise<{ ended: boolean; parent: string | null }> {
  try {
    const json = JSON.parse(await readFile(join(record, 'execution.json'), 'utf8')) as {
      status?: unknown
      parent?: unknown
    }
    const parent = json.parent as { execution?: unknown } | null | undefined
    return {
      ended: json.status === 'completed' || json.status === 'failed',
      parent:
        parent !== null && typeof parent === 'object' && typeof parent.execution === 'string'
          ? parent.execution
          : null,
    }
  } catch {
    return { ended: false, parent: null }
  }
}

// Removes the ended runs in `<records>/pipelines` except the run `keep` and the child runs below
// it (a run whose parent, followed up the line, is `keep`), so that the kept run's links to its
// children still open. A missing folder holds none, and a run that is going on is left alone.
async function removeOtherRuns(records: string, keep: string): Promise<void> {
  const folder = join(records, 'pipelines')
  const entries = await readdir(folder).catch(() => [])
  const found = new Map(
    await Promise.all(
      entries.map(async (name) => [name, await recordOf(join(folder, name))] as const),
    ),
  )
  const below = (name: string): boolean => {
    const seen = new Set<string>()
    for (let at: string | null = name; at !== null && !seen.has(at);) {
      if (at === keep) return true
      seen.add(at)
      at = found.get(at)?.parent ?? null
    }
    return false
  }
  await Promise.all(
    entries
      .filter((name) => found.get(name)?.ended === true && !below(name))
      .map((name) => rm(join(folder, name), { recursive: true, force: true })),
  )
}

// Starts, continues and stops the runs of a host.
export interface RunStarter {
  // A missing or blank folder is the user's home folder. `records` is a card's records folder, where
  // the run is recorded instead of in the work directory; nobody watches such a run, so it is
  // unattended, and does not wait for an answer.
  start(
    pipeline: string,
    input: unknown,
    config: AppConfig,
    folder?: string,
    runName?: string,
    selection?: RunSelection,
    records?: string,
  ): Promise<{ executionId: string }>
  // Goes on with a run that failed or was interrupted, without a terminal, and returns once its events
  // say that it goes on. It is then a run this host started. A run that cannot be continued is
  // CommandRefused, with what the program said.
  continueRun(executionId: string, config: AppConfig): Promise<void>
  // Stops a run this host started; a run it did not start is NotStartedHere (see stopChildRun).
  stop(executionId: string): void
  // Stops every run this host started, and what each started.
  stopAll(): void
}

// What a person tells a waiting run: text, or to take the edge it waits on.
export type RunAnswer = { text: string } | { take: true }

// `synapse-pipeline answer`, `pause`, `resume` or `run --continue` refused: it says why on
// standard error.
export class CommandRefused extends Error {}

// Runs a command of `synapse-pipeline` that tells a run something through its record, and waits for
// it to end. The command finds the record in the work directory `env` names.
async function tellRun(
  binary: string,
  env: NodeJS.ProcessEnv,
  args: readonly [command: string, ...rest: string[]],
): Promise<void> {
  const child = spawn(binary, args, { env, stdio: ['ignore', 'ignore', 'pipe'] })
  let stderr = ''
  child.stderr.on('data', (chunk: Buffer) => {
    if (stderr.length < MAX_STDERR_BYTES) stderr += chunk.toString()
  })
  const code = await new Promise<number | null>((resolve, reject) => {
    child.on('error', () => reject(new RunNotStarted(`${binary} could not be run`)))
    child.on('close', resolve)
  })
  if (code !== 0) {
    throw new CommandRefused(stderr.trim() || `${binary} ${args[0]} ended with ${code}`)
  }
}

// Runs `synapse-pipeline answer <id> -- <text>`, or `answer <id> --take`. The `--` keeps a text
// that is `--take` a text.
export async function answerRun(
  binary: string,
  env: NodeJS.ProcessEnv,
  executionId: string,
  answer: RunAnswer,
): Promise<void> {
  const last = 'take' in answer ? ['--take'] : ['--', answer.text]
  await tellRun(binary, env, ['answer', executionId, ...last])
}

// Runs `synapse-pipeline pause <id>`, which holds the run before its next step.
export async function pauseRun(
  binary: string,
  env: NodeJS.ProcessEnv,
  executionId: string,
): Promise<void> {
  await tellRun(binary, env, ['pause', executionId])
}

// Runs `synapse-pipeline resume <id>`, which lets the run go on.
export async function resumeRun(
  binary: string,
  env: NodeJS.ProcessEnv,
  executionId: string,
): Promise<void> {
  await tellRun(binary, env, ['resume', executionId])
}

// Whether the events in `path` have a `run.continued` after their first `known` bytes.
async function wentOn(path: string, known: number): Promise<boolean> {
  const added = (await readFile(path).catch(() => Buffer.alloc(0))).subarray(known).toString()
  return added.split('\n').some((line) => {
    try {
      return (JSON.parse(line) as { kind?: unknown } | null)?.kind === 'run.continued'
    } catch {
      // Empty, or not written to its end yet.
      return false
    }
  })
}

// What a program that is started for a run is given, and how to see that the run goes on.
interface Launch {
  args: readonly string[]
  cwd: string
  config: AppConfig
  // The folder the run's record is under.
  records: string
  // Written to the standard input; null gives the program none.
  input: string | null
  begun: () => Promise<boolean>
  onExit?: (code: number | null) => void
}

// `binary` is looked up on PATH unless it is a path. `home` is the folder a run
// works in when it is given none. `loginEnvironment` gives each run what the
// user's start-up files export, such as the token of a server its agents use,
// which an app opened from the desktop does not have; it is read for each run.
export function createRunStarter(
  binary: string,
  baseEnv: NodeJS.ProcessEnv,
  home: string = homedir(),
  loginEnvironment: () => Promise<Record<string, string> | null> = () => Promise.resolve(null),
): RunStarter {
  const children = new Map<string, ChildProcess>()

  // Starts the program for the run `id` and waits until the run has begun, which makes it a run this
  // host started: null. A program that ends first, or takes too long, leaves what it said on
  // standard error.
  async function launch(id: string, run: Launch): Promise<string | null> {
    const env = cliEnvironment(runEnvironment(await loginEnvironment(), baseEnv), run.config)
    const child = spawn(binary, run.args, {
      cwd: run.cwd,
      // Always said, so that one the user's start-up files export does not move the record.
      env: { ...env, SYNAPSE_PIPELINE_WORK_DIR: run.records },
      stdio: [run.input === null ? 'ignore' : 'pipe', 'ignore', 'pipe'],
      // Its own process group, so that stop can end the whole tree.
      detached: process.platform !== 'win32',
    })
    let stderr = ''
    let exited = false
    let spawnError: Error | null = null
    child.stderr?.on('data', (chunk: Buffer) => {
      if (stderr.length < MAX_STDERR_BYTES) stderr += chunk.toString()
    })
    child.on('error', (error) => (spawnError = error))
    child.on('exit', (code) => {
      exited = true
      // The same run may have been continued since, by another program.
      if (children.get(id) === child) children.delete(id)
      run.onExit?.(code)
    })
    if (run.input !== null && child.stdin !== null) sendInput(child.stdin, run.input)

    const deadline = Date.now() + FIND_TIMEOUT_MS
    for (;;) {
      // Read first: a run that begins and ends while it is looked for has begun.
      const over = exited || Date.now() > deadline
      if (await run.begun()) {
        if (!exited) children.set(id, child)
        return null
      }
      if (spawnError !== null) throw new RunNotStarted(`${binary} could not be run`)
      if (over) {
        killTree(child)
        // What the program printed may still be on its way out.
        await sleep(POLL_MS)
        return stderr.trim()
      }
      await sleep(POLL_MS)
    }
  }

  return {
    async start(pipeline, input, config, folder, runName, selection, records) {
      if (config.workDir === null) throw new RunNotStarted('no work directory is set')
      const cwd = folder === undefined || folder.trim() === '' ? home : folder
      // A relative folder would resolve against this process's own folder.
      if (!isAbsolute(cwd)) throw new FolderNotFound(`the folder ${cwd} is not an absolute path`)
      if (!(await isDirectory(cwd))) throw new FolderNotFound(`the folder ${cwd} does not exist`)
      if (records !== undefined && !isCardRecords(config.workDir, records))
        throw new RecordsRefused(`${records} is not a card's records folder`)
      const id = drawId()
      const record = join(records ?? config.workDir, 'pipelines', id)

      const args = ['run', pipeline, '--input', '-', '--id', id]
      if (runName !== undefined) args.push('--name', runName)
      if (records !== undefined) args.push('--unattended')
      args.push(...selectionArgs(selection))
      // The run makes its record directory as it begins; a run that is refused
      // exits without making it, and says why on standard error.
      const said = await launch(id, {
        args,
        cwd,
        config,
        records: records ?? config.workDir,
        input: JSON.stringify(input),
        begun: () => isDirectory(record),
        onExit: (code) => {
          // A card keeps only its last completed run: the run that ended well replaces the others.
          if (code === 0 && records !== undefined) void removeOtherRuns(records, id)
        },
      })
      if (said !== null) throw new RunNotStarted(said || 'the run left no record')
      return { executionId: id }
    },

    async continueRun(executionId, config) {
      if (config.workDir === null) throw new RunNotStarted('no work directory is set')
      const events = join(config.workDir, 'pipelines', executionId, 'events.jsonl')
      const known = (await stat(events).catch(() => null))?.size ?? 0
      const said = await launch(executionId, {
        args: ['run', '--continue', executionId],
        // The run works in the folder its record names.
        cwd: home,
        config,
        records: config.workDir,
        input: null,
        begun: () => wentOn(events, known),
      })
      if (said !== null) throw new CommandRefused(said || 'the run did not go on')
    },

    stop(executionId) {
      const child = children.get(executionId)
      if (child === undefined) throw new NotStartedHere('this run was not started by this app')
      killTree(child)
    },

    stopAll() {
      for (const child of children.values()) killTree(child)
    },
  }
}
