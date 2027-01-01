import {
  mkdir,
  mkdtemp,
  readFile,
  readdir,
  readlink,
  realpath,
  rm,
  stat,
  writeFile,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, relative } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { spawnSync } from 'node:child_process'
import { chmod } from 'node:fs/promises'
import { delimiter } from 'node:path'
import {
  contentRootToSet,
  findContentRoot,
  findExecutable,
  planHarnessTab,
  planSession,
  planShell,
  type InjectDeps,
} from './inject.ts'
import type { Harness } from '../shared/transport.ts'
import { sessionAnswer } from './harness/list-answer.ts'
import { HARNESS_PARTS, type HarnessSession } from './harness/registry.ts'

let dir: string
let deps: InjectDeps
let pkg: string
let hook: string
// The harnesses the stand-in for `synapse` says have it installed.
let installed: Harness[]

function has(...harnesses: Harness[]): void {
  installed = harnesses
}

const failing = () => Promise.reject(new Error('synapse could not be run'))

// What the stand-in for `synapse` answers for a session of the harness.
function session(harness: Harness): HarnessSession {
  const command = harness.toLowerCase()
  if (installed.includes(harness)) {
    return { command, args: [], env: {}, loaded: false, note: '' }
  }
  const folder = join(deps.dataDir, command)
  return {
    command,
    args: harness === 'Claude' ? ['--add-dir', join(folder, 'overlay')] : [],
    env: harness === 'Codex' ? { CODEX_HOME: folder } : { SYNAPSE_CONTENT_ROOT: pkg },
    loaded: true,
    note: `A note of ${harness}.`,
  }
}

async function put(path: string, text: string): Promise<void> {
  await mkdir(join(path, '..'), { recursive: true })
  await writeFile(path, text)
}

// A package like the `synapse` one, as far as finding it goes.
async function makePackage(root: string): Promise<void> {
  await mkdir(join(root, 'skills'), { recursive: true })
  await mkdir(join(root, 'harness'), { recursive: true })
}

beforeEach(async () => {
  // Resolved, as the Rust host's tests do: the temporary directory of macOS is
  // under /var, a link to /private/var, and the host gives real paths.
  dir = await realpath(await mkdtemp(join(tmpdir(), 'synapse-desktop-inject-')))
  pkg = join(dir, 'pkg')
  await makePackage(pkg)
  hook = join(dir, 'bin', 'synapse-hook')
  await put(hook, '#!/bin/sh\n')
  installed = []
  deps = {
    synapse: (args) => Promise.resolve(sessionAnswer(session(args[2] as Harness))),
    env: { SYNAPSE_CONTENT_ROOT: pkg, PATH: join(dir, 'bin') },
    home: join(dir, 'home'),
    dataDir: join(dir, 'data'),
  }
  await mkdir(deps.home, { recursive: true })
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

describe('finding the content and the hook', () => {
  it('uses the folder SYNAPSE_CONTENT_ROOT names, and the package of the launcher on PATH', async () => {
    expect(await findContentRoot({ SYNAPSE_CONTENT_ROOT: pkg })).toBe(pkg)
    // A launcher in `<package>/bin`, as npm makes it.
    await put(join(pkg, 'bin', 'synapse'), '#!/bin/sh\n')
    expect(await findContentRoot({ PATH: join(pkg, 'bin') })).toBe(pkg)
  })

  it("gives the app's programs the content root unless one is set", async () => {
    await put(join(pkg, 'bin', 'synapse'), '#!/bin/sh\n')
    expect(await contentRootToSet({ PATH: join(pkg, 'bin') })).toBe(pkg)
    expect(
      await contentRootToSet({ PATH: join(pkg, 'bin'), SYNAPSE_CONTENT_ROOT: '/elsewhere' }),
    ).toBeNull()
  })

  it('finds a program on PATH, and nothing when it is not there', async () => {
    expect(await findExecutable('synapse-hook', join(dir, 'bin'))).toBe(hook)
    expect(await findExecutable('synapse-hook', join(dir, 'nowhere'))).toBeNull()
  })
})

describe('a session', () => {
  it('is what synapse sets up in the data directory', async () => {
    const asked: (readonly string[])[] = []
    const answer: HarnessSession = {
      command: 'codex',
      args: ['--one', 'a b'],
      env: { CODEX_HOME: '/data/codex', SYNAPSE_CONTENT_ROOT: pkg },
      loaded: true,
      note: 'Codex asks you to trust the hooks the first time.',
    }
    const plan = await planSession('Codex', {
      ...deps,
      synapse: (args) => {
        asked.push(args)
        return Promise.resolve(sessionAnswer(answer))
      },
    })
    expect(plan).toEqual(answer)
    expect(asked).toEqual([['harness', 'session', 'Codex', '--dir', deps.dataDir, '--json']])
  })

  it.each([
    ['cannot be run', failing, 'synapse could not be run'],
    [
      'ends badly',
      () =>
        Promise.resolve({ code: 1, stdout: '', stderr: 'synapse-harness: no home\nusage: ...\n' }),
      'synapse-harness: no home',
    ],
    [
      'answers something else',
      () => Promise.resolve({ code: 0, stdout: '{"format":"other"}', stderr: '' }),
      'synapse-harness-session/v1',
    ],
  ])('is the harness as it is with a note when synapse %s', async (_, synapse, why) => {
    const plan = await planSession('Opencode', { ...deps, synapse })
    expect(plan).toMatchObject({ command: 'opencode', args: [], env: {}, loaded: false })
    expect(plan.note).toContain('Synapse could not set OpenCode up, so this is OpenCode as it is: ')
    expect(plan.note).toContain(why)
    expect(plan.note).not.toContain('usage:')
  })
})

const zshAvailable = spawnSync('zsh', ['--version']).status === 0

// Stands in for `synapse-wrap`, says what it was started as and with.
async function standInWrapper(folder = join(dir, 'bin')): Promise<string> {
  const file = join(folder, 'synapse-wrap')
  await put(file, '#!/bin/sh\necho "WRAP $0 $*"\n')
  await chmod(file, 0o755)
  return file
}

async function wrapPlan(name: string): Promise<unknown> {
  return JSON.parse(await readFile(join(deps.dataDir, 'shims', `${name}.json`), 'utf8'))
}

const SHIM_FILES = [
  'claude',
  'claude.json',
  'codex',
  'codex.json',
  'opencode',
  'opencode.json',
  'synapse-pipeline',
  'synapse-pipeline.json',
]

const PIPELINE_PLAN = { env: {}, args: [], tracking: null }

describe('wrapper commands', () => {
  let program: string

  beforeEach(async () => {
    program = await standInWrapper()
  })

  it('are planned with the sessions of all three asked for at once', async () => {
    const asked: string[] = []
    let answer = () => {}
    const held = new Promise<void>((resolve) => (answer = resolve))
    const synapse: InjectDeps['synapse'] = async (args) => {
      asked.push(args[2]!)
      // Not answered before all are asked for, which one after the other would never be.
      if (asked.length === 3) answer()
      await held
      return deps.synapse(args)
    }
    await planShell({ ...deps, synapse, env: { ...deps.env, SHELL: '/bin/bash' } })
    expect(asked).toEqual(['Claude', 'Codex', 'Opencode'])
  })

  it('are made for the harnesses that do not have Synapse installed, and put first on the PATH of a login shell', async () => {
    has('Claude')
    const plan = await planShell({ ...deps, env: { ...deps.env, SHELL: '/bin/bash' } })
    const shims = join(deps.dataDir, 'shims')
    expect(plan.command).toBe('/bin/bash')
    expect(plan.args).toEqual(['-l'])
    expect(plan.loaded).toBe(true)
    // The ones that load Synapse; Claude is wrapped as well, to be followed.
    expect(plan.wrapped).toEqual(['codex', 'opencode'])
    expect((await readdir(shims)).sort()).toEqual(SHIM_FILES)
    for (const name of ['claude', 'codex', 'opencode', 'synapse-pipeline']) {
      expect(await readlink(join(shims, name))).toBe(program)
    }
    expect(await wrapPlan('synapse-pipeline')).toEqual(PIPELINE_PLAN)
    expect(plan.env.SYNAPSE_DESKTOP_AGENT).toBeUndefined()
    expect(await wrapPlan('claude')).toEqual({ env: {}, args: [], tracking: 'claude' })
    expect(await wrapPlan('codex')).toMatchObject({
      tracking: 'codex',
      env: { CODEX_HOME: join(deps.dataDir, 'codex') },
    })
    expect(await wrapPlan('opencode')).toMatchObject({ tracking: 'opencode' })
    expect(plan.env.PATH).toBe(`${shims}${delimiter}${deps.env.PATH}`)
    expect(plan.env.SYNAPSE_SHIM_DIR).toBe(shims)
    expect(plan.env.ZDOTDIR).toBeUndefined()
    expect(plan.note).toBe('')
  })

  it('are made for the harnesses the registry lists, and no others', async () => {
    const parts = HARNESS_PARTS as unknown as (typeof HARNESS_PARTS)[number][]
    const removed = parts.splice(1)
    try {
      const plan = await planShell(deps)
      expect(plan.wrapped).toEqual(['claude'])
      expect((await readdir(join(deps.dataDir, 'shims'))).sort()).toEqual([
        'claude',
        'claude.json',
        'synapse-pipeline',
        'synapse-pipeline.json',
      ])
    } finally {
      parts.push(...removed)
    }
  })

  it('have the arguments that load Synapse in the plan of a harness without it', async () => {
    await planShell({ ...deps, env: { ...deps.env, SHELL: '/bin/bash' } })
    expect(await wrapPlan('claude')).toMatchObject({
      args: expect.arrayContaining(['--add-dir']) as string[],
    })
  })

  it('load nothing when every harness has Synapse installed, but still follow all three', async () => {
    has('Claude', 'Codex', 'Opencode')
    const plan = await planShell(deps)
    expect(plan).toMatchObject({ loaded: false, wrapped: [] })
    expect((await readdir(join(deps.dataDir, 'shims'))).sort()).toEqual(SHIM_FILES)
    expect(plan.note).toBe('')
  })

  it('are made for several shells starting at once', async () => {
    const plans = await Promise.all([
      ...Array.from({ length: 5 }, () => planShell(deps)),
      planSession('Codex', deps),
      planSession('Opencode', deps),
    ])
    expect(plans).toHaveLength(7)
    expect((await readdir(join(deps.dataDir, 'shims'))).sort()).toEqual(SHIM_FILES)
  })

  it('are written again over the ones of an earlier shell', async () => {
    await planShell(deps)
    await planShell(deps)
    expect((await readdir(join(deps.dataDir, 'shims'))).sort()).toEqual(SHIM_FILES)
  })

  it('link to the program by its full path when PATH names its folder relatively', async () => {
    const folder = relative(process.cwd(), join(dir, 'bin'))
    await planShell({ ...deps, env: { ...deps.env, PATH: folder } })
    expect(await readlink(join(deps.dataDir, 'shims', 'claude'))).toBe(program)
  })

  it.skipIf(!zshAvailable)(
    'keep first place in zsh, whatever the user files do to PATH',
    async () => {
      // A user's .zshrc that puts a program of its own ahead of everything.
      const mine = join(dir, 'mine')
      await put(join(mine, 'claude'), '#!/bin/sh\necho MINE\n')
      await chmod(join(mine, 'claude'), 0o755)
      await put(join(deps.home, '.zshrc'), `export PATH="${mine}:$PATH"\n`)
      const plan = await planShell({
        ...deps,
        env: { ...deps.env, SHELL: '/bin/zsh', PATH: `${deps.env.PATH}:/usr/bin:/bin` },
      })
      expect(plan.env.ZDOTDIR).toBe(join(deps.dataDir, 'zdotdir'))
      const out = spawnSync('zsh', ['-l', '-i', '-c', 'command -v claude; claude one'], {
        env: { ...plan.env, HOME: deps.home },
        encoding: 'utf8',
      })
      const shim = join(deps.dataDir, 'shims', 'claude')
      expect(out.stdout.split('\n')[0]).toBe(shim)
      expect(out.stdout).toContain(`WRAP ${shim} one`)
    },
  )
})

describe('a harness tab', () => {
  let program: string
  let folder: string

  beforeEach(async () => {
    program = await standInWrapper()
    folder = join(deps.dataDir, 'pipeline-shim')
  })

  const bash = () => ({ ...deps, env: { ...deps.env, SHELL: '/bin/bash' } })

  it("is marked as an agent's and gets a folder with only the pipeline wrapper", async () => {
    const session = await planSession('Claude', bash())
    // Several tabs can be starting at once, and each writes the folder.
    await Promise.all([planHarnessTab('Claude', bash()), planHarnessTab('Claude', bash())])
    const plan = await planHarnessTab('Claude', bash())
    expect((await readdir(folder)).sort()).toEqual(['synapse-pipeline', 'synapse-pipeline.json'])
    expect(await readlink(join(folder, 'synapse-pipeline'))).toBe(program)
    expect(JSON.parse(await readFile(join(folder, 'synapse-pipeline.json'), 'utf8'))).toEqual(
      PIPELINE_PLAN,
    )
    // The harness itself is started unwrapped.
    expect(plan).toEqual({
      ...session,
      env: { ...session.env, SYNAPSE_DESKTOP_AGENT: '1', SYNAPSE_SHIM_DIR: folder },
    })
  })

  it('has the wrapper with Synapse installed too, and only the mark without the program', async () => {
    has('Codex')
    const wrapped = await planHarnessTab('Codex', bash())
    expect(wrapped).toMatchObject({ loaded: false, env: { SYNAPSE_SHIM_DIR: folder } })
    await rm(program)
    const bare = await planHarnessTab('Codex', bash())
    expect(bare.env).toEqual({ SYNAPSE_DESKTOP_AGENT: '1' })
  })

  it('gets a copy of the wrapper on Windows', async () => {
    const windows: InjectDeps = { ...bash(), platform: 'win32' }
    await planHarnessTab('Claude', windows)
    await planHarnessTab('Claude', windows)
    expect((await readdir(folder)).sort()).toEqual([
      'synapse-pipeline.exe',
      'synapse-pipeline.json',
    ])
  })

  it.skipIf(!zshAvailable)(
    'keeps the wrapper first in a shell it runs, whether or not that is interactive',
    async () => {
      const mine = join(dir, 'mine')
      await put(join(mine, 'synapse-pipeline'), '#!/bin/sh\n')
      await chmod(join(mine, 'synapse-pipeline'), 0o755)
      await put(join(deps.home, '.zshenv'), `export PATH="${mine}:$PATH"\n`)
      const plan = await planHarnessTab('Claude', {
        ...deps,
        env: { ...deps.env, SHELL: '/bin/zsh' },
      })
      for (const flags of [['-c'], ['-l', '-c']]) {
        const out = spawnSync('zsh', [...flags, 'command -v synapse-pipeline'], {
          env: { ...plan.env, HOME: deps.home, PATH: `${folder}:/usr/bin:/bin` },
          encoding: 'utf8',
        })
        expect(out.stdout.trim()).toBe(join(folder, 'synapse-pipeline'))
      }
    },
  )
})

describe('a shell without the wrapper program', () => {
  it('starts unwrapped, says so and writes nothing', async () => {
    const plan = await planShell({ ...deps, env: { ...deps.env, SHELL: '/bin/zsh' } })
    expect(plan).toMatchObject({
      command: '/bin/zsh',
      args: ['-l'],
      env: {},
      loaded: false,
      wrapped: [],
    })
    expect(plan.note).toContain('synapse-wrap was not found')
    await expect(stat(deps.dataDir)).rejects.toThrow()
  })
})

describe('the zsh files of a shell', () => {
  beforeEach(async () => {
    await standInWrapper()
  })

  it('are read from the user’s ZDOTDIR, else the home folder', async () => {
    const mine = await planShell({
      ...deps,
      env: { ...deps.env, SHELL: '/bin/zsh', ZDOTDIR: '/mine' },
    })
    expect(mine.env.SYNAPSE_USER_ZDOTDIR).toBe('/mine')
    const home = await planShell({ ...deps, env: { ...deps.env, SHELL: '/bin/zsh' } })
    expect(home.env.SYNAPSE_USER_ZDOTDIR).toBe(deps.home)
  })

  it.skipIf(!zshAvailable)(
    'are the user’s own, read once, in a shell started from a shell of the app',
    async () => {
      await put(join(deps.home, '.zshrc'), 'export FROM_USER_ZSHRC=yes\n')
      const env = { ...deps.env, SHELL: '/bin/zsh', PATH: `${deps.env.PATH}:/usr/bin:/bin` }
      const outer = await planShell({ ...deps, env })
      // The app started again from that shell: it has the shell's ZDOTDIR, the app's own folder.
      const inner = await planShell({
        ...deps,
        env: {
          ...env,
          ZDOTDIR: outer.env.ZDOTDIR,
          SYNAPSE_USER_ZDOTDIR: outer.env.SYNAPSE_USER_ZDOTDIR,
        },
      })
      expect(inner.env.SYNAPSE_USER_ZDOTDIR).toBe(deps.home)
      const out = spawnSync('zsh', ['-l', '-i', '-c', 'echo "user=$FROM_USER_ZSHRC"'], {
        env: { ...inner.env, HOME: deps.home },
        encoding: 'utf8',
      })
      expect(out.stdout).toContain('user=yes')
      expect(out.stderr).not.toContain('recursion')
    },
  )

  it('report the folder as OSC 7 before each prompt, after the user’s .zshrc is read', async () => {
    const plan = await planShell({ ...deps, env: { ...deps.env, SHELL: '/bin/zsh' } })
    const zshrc = await readFile(join(plan.env.ZDOTDIR!, '.zshrc'), 'utf8')
    const user = zshrc.indexOf('"$SYNAPSE_USER_ZDOTDIR/.zshrc"')
    const hook = zshrc.indexOf('add-zsh-hook precmd _synapse_osc7')
    expect(user).toBeGreaterThanOrEqual(0)
    expect(hook).toBeGreaterThan(user)
  })

  it.skipIf(!zshAvailable)('print the folder as OSC 7 when precmd runs', async () => {
    const env = { ...deps.env, SHELL: '/bin/zsh', PATH: `${deps.env.PATH}:/usr/bin:/bin` }
    const plan = await planShell({ ...deps, env })
    const folder = join(dir, 'a folder')
    await mkdir(folder, { recursive: true })
    const out = spawnSync('zsh', ['-i', '-c', 'for f in $precmd_functions; do $f; done'], {
      cwd: folder,
      env: { ...plan.env, HOME: deps.home },
      encoding: 'utf8',
    })
    // eslint-disable-next-line no-control-regex
    const osc7 = /\x1b\]7;file:\/\/[^/\x1b]*(\/[^\x1b]*)\x1b\\/.exec(out.stdout)
    expect(osc7?.[1]).toBe(await realpath(folder))
  })
})

// Windows is named to the host, so that its shell is planned on every platform.
describe('a shell on Windows', () => {
  let shims: string
  let windows: InjectDeps

  beforeEach(async () => {
    await standInWrapper()
    shims = join(deps.dataDir, 'shims')
    windows = {
      ...deps,
      platform: 'win32',
      env: {
        SYNAPSE_CONTENT_ROOT: pkg,
        Path: join(dir, 'bin'),
        COMSPEC: 'C:\\Windows\\system32\\cmd.exe',
      },
    }
  })

  const FILES = SHIM_FILES.map((file) => (file.endsWith('.json') ? file : `${file}.exe`))

  it('is COMSPEC without -l, with copies of the wrapper first on the Path', async () => {
    const plan = await planShell(windows)
    expect(plan.command).toBe('C:\\Windows\\system32\\cmd.exe')
    expect(plan.args).toEqual([])
    // Spelled as the environment spells it, so that there is one such variable.
    expect(plan.env).toEqual({ Path: `${shims};${join(dir, 'bin')}`, SYNAPSE_SHIM_DIR: shims })
    expect((await readdir(shims)).sort()).toEqual(FILES)
    expect(await readFile(join(shims, 'claude.exe'), 'utf8')).toContain('WRAP')
    expect((await stat(join(shims, 'claude.exe'))).isFile()).toBe(true)
    expect(await wrapPlan('claude')).toMatchObject({ tracking: 'claude' })
  })

  it('is cmd.exe with no COMSPEC, and the shell SHELL names when it is set', async () => {
    const bare = await planShell({ ...windows, env: { ...windows.env, COMSPEC: undefined } })
    expect(bare).toMatchObject({ command: 'cmd.exe', args: [] })
    const named = await planShell({ ...windows, env: { ...windows.env, SHELL: 'C:\\bash.exe' } })
    expect(named).toMatchObject({ command: 'C:\\bash.exe', args: ['-l'] })
  })

  it('moves a copy that cannot be removed aside, and removes such a copy later', async () => {
    // A folder cannot be removed as a file is, as a running program cannot on Windows.
    await mkdir(join(shims, 'claude.exe'), { recursive: true })
    await put(join(shims, 'codex.earlier.old'), 'moved aside')
    await planShell(windows)
    expect((await stat(join(shims, 'claude.exe'))).isFile()).toBe(true)
    const left = (await readdir(shims)).filter((file) => file.endsWith('.old'))
    expect(left).toHaveLength(1)
    expect(left[0]).toMatch(/^claude\..*\.old$/)
  })
})
