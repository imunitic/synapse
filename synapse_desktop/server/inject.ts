// Starting a harness with the bundled Synapse loaded for that session only: its
// skills, commands and hooks come from directories of the app's own, which the
// harness is pointed at, and nothing is written into the harness's own
// configuration. A harness that has Synapse installed is used as it is.

import {
  copyFile,
  cp,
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

export interface InjectDeps {
  env: Record<string, string | undefined>
  home: string
  // Where the app keeps what it makes for a harness; one folder for each.
  dataDir: string
  // The platform the sessions are for; this one's when it is not given.
  platform?: NodeJS.Platform
}

function isWindows(deps: InjectDeps): boolean {
  return (deps.platform ?? process.platform) === 'win32'
}

const HOOK_NAME = 'synapse-hook'

const COMMANDS: Record<Harness, string> = {
  Claude: 'claude',
  Codex: 'codex',
  Opencode: 'opencode',
}

const LABELS: Record<Harness, string> = {
  Claude: 'Claude Code',
  Codex: 'Codex',
  Opencode: 'OpenCode',
}

async function isFile(path: string): Promise<boolean> {
  return (await stat(path).catch(() => null))?.isFile() ?? false
}

// The folder with the skills, commands and harness files of the `synapse`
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

// Whether the harness has Synapse installed: the hook in the file that
// `synapse-setup configure` writes it to, or the OpenCode plugin it installs.
export async function isInstalled(harness: Harness, home: string): Promise<boolean> {
  const mentionsHook = async (file: string) =>
    (await readFile(file, 'utf8').catch(() => '')).includes(HOOK_NAME)
  switch (harness) {
    case 'Claude':
      return mentionsHook(join(home, '.claude', 'settings.json'))
    case 'Codex':
      return mentionsHook(join(home, '.codex', 'hooks.json'))
    case 'Opencode':
      return isFile(join(home, '.config', 'opencode', 'plugin', 'synapse.js'))
  }
}

// A hooks template with the bare `synapse-hook` at the start of each command
// replaced by where the program is.
export async function renderHooks(
  templatePath: string,
  hookBinary: string,
): Promise<{ hooks: Record<string, unknown> }> {
  const template = JSON.parse(await readFile(templatePath, 'utf8')) as {
    hooks: Record<string, { hooks: { command: string }[] }[]>
  }
  for (const groups of Object.values(template.hooks)) {
    for (const group of groups) {
      for (const hook of group.hooks) {
        if (hook.command.startsWith(`${HOOK_NAME} `)) {
          hook.command = shellWord(slashed(hookBinary)) + hook.command.slice(HOOK_NAME.length)
        }
      }
    }
  }
  return template
}

// What a shell would split or read in a path: a space, a quote, an escape or any
// of the characters it gives a meaning to. A `~` is only read at the start of a
// word and a path is absolute, so a short Windows name such as `RUNNER~1` is not
// quoted.
const NEEDS_QUOTING = /[\s'"\\$`&;|<>()*?[\]{}!#^%]/

// A path as the first word of a shell command: as it is when nothing in it needs
// quoting, else in double quotes with `\`, `"`, `$` and the backtick escaped.
export function shellWord(path: string): string {
  if (!NEEDS_QUOTING.test(path)) return path
  return `"${path.replace(/[\\"$`]/g, '\\$&')}"`
}

// `/` between the parts on Windows: the command runs through a shell that may
// read `\` as an escape.
function slashed(path: string): string {
  return process.platform === 'win32' ? path.replaceAll('\\', '/') : path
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

async function skillNames(root: string): Promise<string[]> {
  const entries = await readdir(root, { withFileTypes: true }).catch(() => [])
  return entries.filter((e) => e.isDirectory()).map((e) => e.name)
}

// Every skill of `from` as `<to>/<name>/SKILL.md`.
async function copySkills(from: string, to: string): Promise<void> {
  for (const name of await skillNames(from)) {
    await mkdir(join(to, name), { recursive: true })
    await copyFile(join(from, name, 'SKILL.md'), join(to, name, 'SKILL.md'))
  }
}

async function copyCommands(from: string, to: string): Promise<void> {
  await mkdir(to, { recursive: true })
  for (const file of await readdir(from)) {
    if (file.endsWith('.md')) await copyFile(join(from, file), join(to, file))
  }
}

async function claudeSession(
  dir: string,
  root: string,
  hookBinary: string | null,
  dataDir: string,
) {
  const overlay = join(dir, 'overlay')
  await resetDir(dataDir, overlay)
  await copySkills(join(root, 'skills'), join(overlay, '.claude', 'skills'))
  await copyCommands(join(root, 'commands'), join(overlay, '.claude', 'commands'))
  const settings: Record<string, unknown> = { env: { SYNAPSE_CONTENT_ROOT: root } }
  if (hookBinary !== null) {
    settings.hooks = (
      await renderHooks(join(root, 'harness', 'claude', 'hooks.json'), hookBinary)
    ).hooks
  }
  const settingsFile = join(dir, 'settings.json')
  await writeFile(settingsFile, JSON.stringify(settings, null, 2) + '\n')
  return {
    args: ['--add-dir', overlay, '--settings', settingsFile],
    env: { SYNAPSE_CONTENT_ROOT: root },
  }
}

// The trust a person gave this home's hooks, which the new config keeps.
function trustBlocks(config: string, hooksFile: string): string {
  const blocks = config.match(/^\[hooks\.state\."[^"\n]*"\]\n(?:(?!\[)[^\n]*\n?)*/gm) ?? []
  return blocks.filter((block) => block.startsWith(`[hooks.state."${hooksFile}:`)).join('')
}

async function codexSession(
  dir: string,
  root: string,
  hookBinary: string | null,
  deps: InjectDeps,
) {
  await mkdir(dir, { recursive: true })
  const real = join(deps.home, '.codex')
  // The login of the user's own Codex.
  const auth = join(dir, 'auth.json')
  await rm(auth, { force: true })
  // A link takes privileges on Windows, so it is a copy there.
  const link = isWindows(deps) ? copyFile : symlink
  if (await isFile(join(real, 'auth.json'))) await link(join(real, 'auth.json'), auth)

  // The user's settings, with the trust given to this home's hooks as it was.
  const hooksFile = join(dir, 'hooks.json')
  const before = await readFile(join(dir, 'config.toml'), 'utf8').catch(() => '')
  const users = await readFile(join(real, 'config.toml'), 'utf8').catch(() => '')
  const kept = trustBlocks(before, hooksFile)
  await writeFile(
    join(dir, 'config.toml'),
    users + (users.endsWith('\n') || users === '' ? '' : '\n') + (kept === '' ? '' : `\n${kept}`),
  )

  const skills = join(dir, 'skills')
  await resetDir(deps.dataDir, skills)
  await copySkills(join(root, 'skills'), skills)
  for (const name of await skillNames(join(root, 'harness', 'codex', 'skills'))) {
    await cp(join(root, 'harness', 'codex', 'skills', name), join(skills, name), {
      recursive: true,
    })
  }
  if (hookBinary !== null) {
    const hooks = await renderHooks(join(root, 'harness', 'codex', 'hooks.json'), hookBinary)
    await writeFile(hooksFile, JSON.stringify(hooks, null, 2) + '\n')
  } else {
    await rm(hooksFile, { force: true })
  }
  return { args: [], env: { CODEX_HOME: dir, SYNAPSE_CONTENT_ROOT: root } }
}

async function opencodeSession(
  dir: string,
  root: string,
  hookBinary: string | null,
  dataDir: string,
) {
  for (const sub of ['skill', 'command', 'plugin']) await resetDir(dataDir, join(dir, sub))
  await copySkills(join(root, 'skills'), join(dir, 'skill'))
  // A model is shown skills and not commands, so the instructions the commands carry
  // are skills here too, the ones Codex gets.
  for (const name of await skillNames(join(root, 'harness', 'codex', 'skills'))) {
    await cp(join(root, 'harness', 'codex', 'skills', name), join(dir, 'skill', name), {
      recursive: true,
    })
  }
  await copyCommands(join(root, 'commands'), join(dir, 'command'))
  if (hookBinary !== null) {
    const template = await readFile(
      join(root, 'harness', 'opencode', 'plugin', 'synapse.js'),
      'utf8',
    )
    await writeFile(
      join(dir, 'plugin', 'synapse.js'),
      template.replace('"__SYNAPSE_HOOK_BIN__"', JSON.stringify(slashed(hookBinary))),
    )
  }
  return { args: [], env: { OPENCODE_CONFIG_DIR: dir, SYNAPSE_CONTENT_ROOT: root } }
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
  const command = COMMANDS[harness]
  const label = LABELS[harness]
  if (await isInstalled(harness, deps.home)) {
    return {
      command,
      args: [],
      env: {},
      loaded: false,
      note: '',
    }
  }
  const root = await findContentRoot(deps.env)
  if (root === null) {
    return {
      command,
      args: [],
      env: {},
      loaded: false,
      note: `The Synapse content was not found, so this is ${label} as it is.`,
    }
  }
  const hookBinary = await findExecutable(HOOK_NAME, deps.env.PATH ?? '')
  const dir = join(deps.dataDir, harness.toLowerCase())
  await mkdir(dir, { recursive: true })
  const made =
    harness === 'Claude'
      ? await claudeSession(dir, root, hookBinary, deps.dataDir)
      : harness === 'Codex'
        ? await codexSession(dir, root, hookBinary, deps)
        : await opencodeSession(dir, root, hookBinary, deps.dataDir)
  const hooks = hookBinary === null ? ` Its hooks are not loaded: ${HOOK_NAME} was not found.` : ''
  const trust =
    harness === 'Codex' && hookBinary !== null
      ? ' Codex asks you to trust the hooks the first time.'
      : ''
  return {
    command,
    ...made,
    loaded: true,
    note: `${hooks}${trust}`.trim(),
  }
}

// The program that stands for a harness in a shell of the app: under the harness's
// name it reads `<name>.json` beside itself and starts the next one on PATH.
const WRAP_NAME = 'synapse-wrap'

// What `<name>.json` holds; `tracking` is the harness whose sessions are followed.
interface WrapPlan {
  env: Record<string, string>
  args: string[]
  tracking: 'claude' | 'codex' | 'opencode' | null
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

  const wrapped: { name: string; plan: SessionPlan; tracking: WrapPlan['tracking'] }[] = []
  for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
    const plan = await makeSession(harness, deps)
    // Every harness is wrapped to follow its conversation, whether or not Synapse is loaded
    // into it.
    const tracking: WrapPlan['tracking'] =
      harness === 'Claude' ? 'claude' : harness === 'Codex' ? 'codex' : 'opencode'
    wrapped.push({ name: plan.command, plan, tracking })
  }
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
