// Starting a harness with the bundled Synapse loaded for that session only, as
// `synapse harness session` sets it up in the app's data directory, and starting a
// shell in which the harnesses typed into it are started that way.

import {
  copyFile,
  mkdir,
  readdir,
  readFile,
  readlink,
  realpath,
  rename,
  rm,
  stat,
  symlink,
  writeFile,
} from 'node:fs/promises'
import { randomUUID } from 'node:crypto'
import { basename, delimiter, dirname, isAbsolute, join, relative, resolve } from 'node:path'
import type { Harness } from '../shared/transport.ts'
import { isDirectory } from './fs-checks.ts'
import {
  HARNESS_PARTS,
  HARNESS_RUNS,
  labelOf,
  SessionNotSetUp,
  setUpSession,
  type RunSynapse,
} from './harness/registry.ts'
import type { Registration } from './transcripts.ts'

// How a program is started for a terminal or a headless session.
export interface SessionPlan {
  // What to run, and what it is given besides the user's own environment.
  command: string
  args: string[]
  env: Record<string, string>
  // The bundled Synapse is loaded for this session.
  loaded: boolean
  // What is said to the person about it.
  note: string
}

// What planning a session looks at.
export interface InjectDeps {
  env: Record<string, string | undefined>
  home: string
  // Where the app keeps what it makes for a harness; one folder for each.
  dataDir: string
  // Sets up a session of a harness.
  synapse: RunSynapse
  // The platform the sessions are for; this one's when it is not given.
  platform?: NodeJS.Platform
}

function isWindows(deps: InjectDeps): boolean {
  return (deps.platform ?? process.platform) === 'win32'
}

async function isFile(path: string): Promise<boolean> {
  return (await stat(path).catch(() => null))?.isFile() ?? false
}

// The folder with the skills and harness files of the `synapse`
// package: named by SYNAPSE_CONTENT_ROOT, else the package the launcher on PATH
// belongs to, else the one of this checkout.
export async function findContentRoot(
  env: Record<string, string | undefined>,
): Promise<string | null> {
  const candidates: string[] = []
  if (env.SYNAPSE_CONTENT_ROOT) candidates.push(env.SYNAPSE_CONTENT_ROOT)
  const launcher = await findExecutable('synapse', env.PATH ?? '')
  if (launcher !== null) {
    const real = await realpath(launcher).catch(() => null)
    if (real !== null) candidates.push(join(dirname(real), '..'))
  }
  candidates.push(resolve(import.meta.dirname, '..', '..', 'packages', 'synapse'))
  for (const candidate of candidates) {
    if (
      (await isDirectory(join(candidate, 'skills'))) &&
      (await isDirectory(join(candidate, 'harness')))
    ) {
      return resolve(candidate)
    }
  }
  return null
}

// The SYNAPSE_CONTENT_ROOT to give the app's own programs, when the environment sets none: a
// `synapse` with no launcher to set it, as the one the app is bundled with, lists none of the
// shipped views and reports without it. Null when one is set or none is found.
export async function contentRootToSet(
  env: Record<string, string | undefined>,
): Promise<string | null> {
  return env.SYNAPSE_CONTENT_ROOT ? null : findContentRoot(env)
}

// The first file of that name on PATH.
export async function findExecutable(name: string, pathVariable: string): Promise<string | null> {
  const names = process.platform === 'win32' ? [`${name}.exe`, name] : [name]
  for (const dir of pathVariable.split(delimiter).filter(Boolean)) {
    for (const file of names) {
      if (await isFile(join(dir, file))) return join(dir, file)
    }
  }
  return null
}

// Empties a folder of the app's own, which must be inside its data directory.
async function resetDir(dataDir: string, dir: string): Promise<void> {
  const inside = relative(dataDir, dir)
  if (inside === '' || inside.startsWith('..') || isAbsolute(inside)) {
    throw new Error(`${dir} is not inside ${dataDir}`)
  }
  await rm(dir, { recursive: true, force: true })
  await mkdir(dir, { recursive: true })
}

// Plans are made one at a time: each empties and writes again folders that the others write too.
let planning: Promise<unknown> = Promise.resolve()

function oneAtATime<T>(make: () => Promise<T>): Promise<T> {
  const made = planning.then(make)
  planning = made.catch(() => {})
  return made
}

// How to start the harness for one session.
export function planSession(harness: Harness, deps: InjectDeps): Promise<SessionPlan> {
  return oneAtATime(() => makeSession(harness, deps))
}

async function makeSession(harness: Harness, deps: InjectDeps): Promise<SessionPlan> {
  try {
    return await setUpSession(deps.synapse, harness, deps.dataDir)
  } catch (error) {
    if (!(error instanceof SessionNotSetUp)) throw error
    const label = labelOf(harness)
    return {
      command: HARNESS_RUNS[harness].registeredAs,
      args: [],
      env: {},
      loaded: false,
      note: `Synapse could not set ${label} up, so this is ${label} as it is: ${error.message}`,
    }
  }
}

// The program that stands for a harness in a shell of the app: under the harness's
// name it reads `<name>.json` beside itself and starts the next one on PATH.
const WRAP_NAME = 'synapse-wrap'

// What `<name>.json` holds; `tracking` is the harness whose sessions are followed.
interface WrapPlan {
  env: Record<string, string>
  args: string[]
  tracking: Registration['harness'] | null
}

// The command whose calls the app takes over for an agent, and the plan of its wrapper, which adds
// nothing to a call.
const PIPELINE_NAME = 'synapse-pipeline'
const PIPELINE_PLAN: WrapPlan = { env: {}, args: [], tracking: null }

// Says that a program was started by an agent.
const AGENT_MARK = 'SYNAPSE_DESKTOP_AGENT'

// zsh reads its files from ZDOTDIR. These read the user's own, and then put the
// folder of the commands first on PATH again, whatever the user's files did to it.
// The .zshrc also reports the shell's folder as OSC 7 before each prompt, so a
// `cd` reaches the bar under the terminal.
const ZSH_FILES = ['.zshenv', '.zprofile', '.zshrc', '.zlogin'] as const

function zshFile(name: (typeof ZSH_FILES)[number]): string {
  const user = `[ -f "$SYNAPSE_USER_ZDOTDIR/${name}" ] && . "$SYNAPSE_USER_ZDOTDIR/${name}"`
  // In every file, as a shell that is not interactive does not read .zshrc.
  const first = `if [ -n "$SYNAPSE_SHIM_DIR" ]; then
  path=("$SYNAPSE_SHIM_DIR" \${path:#"$SYNAPSE_SHIM_DIR"})
fi`
  if (name !== '.zshrc') return `${user}\n${first}\n`
  return `${user}
${first}
autoload -Uz add-zsh-hook
_synapse_osc7() { printf '\\033]7;file://%s%s\\033\\\\' "\${HOST}" "\${PWD}" }
add-zsh-hook precmd _synapse_osc7
`
}

// How a shell is started so that the harnesses typed into it have Synapse.
export interface ShellPlan extends SessionPlan {
  // The programs that start with Synapse loaded.
  wrapped: string[]
}

// Makes the wrappers folder ready to be written. On Windows it is not emptied, as a wrapper may be
// running; the copies moved aside earlier go when they can.
async function readyShims(deps: InjectDeps, shims: string): Promise<void> {
  if (!isWindows(deps)) return resetDir(deps.dataDir, shims)
  await mkdir(shims, { recursive: true })
  for (const file of await readdir(shims)) {
    if (file.endsWith('.old')) await rm(join(shims, file), { force: true }).catch(() => {})
  }
}

// Puts the wrapper program in its folder under the name of a harness: a link to it, and on Windows,
// where a link takes privileges, a copy. Windows lets a program that is running be renamed, and not
// removed or written over, so a copy that cannot be removed is moved out of the way.
async function placeProgram(
  deps: InjectDeps,
  program: string,
  shims: string,
  name: string,
): Promise<void> {
  if (!isWindows(deps)) return symlink(program, join(shims, name))
  const file = join(shims, `${name}.exe`)
  await rm(file, { force: true }).catch(() =>
    rename(file, join(shims, `${name}.${randomUUID()}.old`)),
  )
  await copyFile(program, file)
}

// The variable that holds the folders of the programs. Windows takes it in any case and spells it
// `Path`, and an environment that was copied keeps the spelling, so what is set must have it too.
function pathName(deps: InjectDeps): string {
  if (!isWindows(deps)) return 'PATH'
  return Object.keys(deps.env).find((name) => name.toUpperCase() === 'PATH') ?? 'PATH'
}

// The shell of a shell tab. On Windows one with no `SHELL` set is `COMSPEC`, which takes no `-l`.
function userShell(deps: InjectDeps): { command: string; args: string[] } {
  if (deps.env.SHELL) return { command: deps.env.SHELL, args: ['-l'] }
  if (isWindows(deps)) return { command: deps.env.COMSPEC || 'cmd.exe', args: [] }
  const platform = deps.platform ?? process.platform
  return { command: platform === 'darwin' ? '/bin/zsh' : '/bin/sh', args: ['-l'] }
}

// Writes a file of the app's own unless it holds that already, so that a shell or a wrapper that is
// reading it does not find it half written.
async function writeChanged(file: string, contents: string): Promise<void> {
  if ((await readFile(file, 'utf8').catch(() => null)) === contents) return
  await writeFile(file, contents)
}

// For zsh, the files that keep the wrappers folder first on `PATH` whatever the user's files do.
async function zshEnvironment(deps: InjectDeps, shell: string): Promise<Record<string, string>> {
  if (basename(shell) !== 'zsh') return {}
  const zdotdir = join(deps.dataDir, 'zdotdir')
  await mkdir(zdotdir, { recursive: true })
  for (const name of ZSH_FILES) await writeChanged(join(zdotdir, name), zshFile(name))
  // A shell of the app started from one of its own shells has the app's ZDOTDIR, whose
  // files would read themselves; the user's own folder is the one that shell was given.
  return {
    SYNAPSE_USER_ZDOTDIR: deps.env.SYNAPSE_USER_ZDOTDIR || deps.env.ZDOTDIR || deps.home,
    ZDOTDIR: zdotdir,
  }
}

// The wrapper program on PATH, by its full path: a link to a relative one would be read from the
// folder the link is in.
async function findWrapper(deps: InjectDeps): Promise<string | null> {
  const found = await findExecutable(WRAP_NAME, deps.env[pathName(deps)] ?? '')
  return found === null ? null : resolve(found)
}

// Puts the wrapper in a folder that running harnesses use: what is there stays until it is replaced
// in one step, and several sessions can be starting at once.
async function keepProgram(
  deps: InjectDeps,
  program: string,
  folder: string,
  name: string,
): Promise<void> {
  if (isWindows(deps)) {
    const held = await readFile(join(folder, `${name}.exe`)).catch(() => null)
    if (held?.equals(await readFile(program))) return
    return placeProgram(deps, program, folder, name)
  }
  const file = join(folder, name)
  if ((await readlink(file).catch(() => null)) === program) return
  const next = join(folder, `.${name}.${randomUUID()}`)
  await symlink(program, next)
  await rename(next, file)
}

// How to start a harness in a tab of its own: as `planSession`, marked as an agent's, with a folder
// that has only the wrapper of `synapse-pipeline`, named by `SYNAPSE_SHIM_DIR`, for the caller to put
// first on the `PATH` the harness is given.
export function planHarnessTab(harness: Harness, deps: InjectDeps): Promise<SessionPlan> {
  return oneAtATime(() => makeHarnessTab(harness, deps))
}

async function makeHarnessTab(harness: Harness, deps: InjectDeps): Promise<SessionPlan> {
  const plan = await makeSession(harness, deps)
  const env: Record<string, string> = { ...plan.env, [AGENT_MARK]: '1' }
  const program = await findWrapper(deps)
  if (program === null) return { ...plan, env }
  const folder = join(deps.dataDir, 'pipeline-shim')
  await mkdir(folder, { recursive: true })
  await writeChanged(join(folder, `${PIPELINE_NAME}.json`), JSON.stringify(PIPELINE_PLAN))
  await keepProgram(deps, program, folder, PIPELINE_NAME)
  env.SYNAPSE_SHIM_DIR = folder
  return { ...plan, env: { ...env, ...(await zshEnvironment(deps, userShell(deps).command)) } }
}

// How to start the user's login shell. `claude`, `codex` and `opencode` typed in it load the bundled
// Synapse for that run, unless it is installed: the folder first on its `PATH` has `synapse-wrap`
// under each name, with its plan, and under `synapse-pipeline`.
export function planShell(deps: InjectDeps): Promise<ShellPlan> {
  return oneAtATime(() => makeShell(deps))
}

async function makeShell(deps: InjectDeps): Promise<ShellPlan> {
  const { command: shell, args } = userShell(deps)
  const plain = (note: string): ShellPlan => ({
    command: shell,
    args,
    env: {},
    loaded: false,
    note,
    wrapped: [],
  })
  const variable = pathName(deps)
  const path = deps.env[variable] ?? ''
  const program = await findWrapper(deps)
  if (program === null) {
    return plain(`Your shell. The harnesses are not wrapped in it: ${WRAP_NAME} was not found.`)
  }

  // At once, so that a shell starts in the time of one: each writes a folder of its own.
  const wrapped: { name: string; plan: SessionPlan; tracking: WrapPlan['tracking'] }[] =
    await Promise.all(
      HARNESS_PARTS.map(async ({ harness }) => {
        const plan = await makeSession(harness, deps)
        // Every harness is wrapped to follow its conversation, whether or not Synapse is loaded
        // into it.
        const tracking = HARNESS_RUNS[harness].registeredAs
        return { name: plan.command, plan, tracking }
      }),
    )
  if (wrapped.length === 0) return plain('')

  const shims = join(deps.dataDir, 'shims')
  await readyShims(deps, shims)
  for (const { name, plan, tracking } of wrapped) {
    const file: WrapPlan = { env: plan.env, args: plan.args, tracking }
    // The plan first, so that a name that is there has its plan.
    await writeFile(join(shims, `${name}.json`), JSON.stringify(file))
    await placeProgram(deps, program, shims, name)
  }
  await writeFile(join(shims, `${PIPELINE_NAME}.json`), JSON.stringify(PIPELINE_PLAN))
  await placeProgram(deps, program, shims, PIPELINE_NAME)
  const env: Record<string, string> = {
    [variable]: [shims, path].filter(Boolean).join(isWindows(deps) ? ';' : delimiter),
    SYNAPSE_SHIM_DIR: shims,
  }
  Object.assign(env, await zshEnvironment(deps, shell))
  const names = wrapped.filter((w) => w.plan.loaded).map((w) => w.name)
  return {
    command: shell,
    args,
    env,
    loaded: names.length > 0,
    note: '',
    wrapped: names,
  }
}
