// What each harness has installed of Synapse, as `synapse harness list` says, and
// the Synapse this app would install, found as the programs on PATH.

import { execFile } from 'node:child_process'
import { readFile, realpath, stat } from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'
import type {
  BundledSynapse,
  Integration,
  IntegrationState,
  Integrations,
} from '../shared/transport.ts'
import { findContentRoot, findExecutable } from './inject.ts'
import { isDirectory } from './fs-checks.ts'
import { listHarnesses, type HarnessState, type RunSynapse } from './harness/registry.ts'

const HOOK_NAME = 'synapse-hook'
const EXE = process.platform === 'win32' ? '.exe' : ''

// What inspecting the harnesses' installations looks at.
export interface IntegrationDeps {
  env: Record<string, string | undefined>
  synapse: RunSynapse
  // The version a program says it is, or null when it cannot be run.
  versionOf: (program: string) => Promise<string | null>
}

async function isFile(path: string): Promise<boolean> {
  return (await stat(path).catch(() => null))?.isFile() ?? false
}

// What `program --version` prints after the program's name.
export function versionOfProgram(program: string): Promise<string | null> {
  return new Promise((done) => {
    execFile(program, ['--version'], { timeout: 5000 }, (error, stdout) => {
      done(error ? null : (/^\S+ (\S+)/m.exec(stdout)?.[1] ?? null))
    })
  })
}

// The folder of the `synapse-pipeline` package, with its skills: named by the
// launcher on PATH, else the one of this checkout.
export async function findPipelineRoot(
  env: Record<string, string | undefined>,
): Promise<string | null> {
  const candidates: string[] = []
  const launcher = await findExecutable('synapse-pipeline', env.PATH ?? '')
  if (launcher !== null) {
    const real = await realpath(launcher).catch(() => null)
    if (real !== null) candidates.push(join(dirname(real), '..'))
  }
  candidates.push(resolve(import.meta.dirname, '..', '..', 'packages', 'synapse-pipeline'))
  for (const candidate of candidates) {
    if (await isDirectory(join(candidate, 'skills'))) return resolve(candidate)
  }
  return null
}

// The numbers and the pre-release part of a version, as `1.2.3` or `1.2.3-rc1`.
function parseVersion(text: string): { numbers: number[]; pre: string | null } | null {
  const match = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$/.exec(text)
  if (match === null) return null
  return { numbers: [1, 2, 3].map((i) => Number(match[i])), pre: match[4] ?? null }
}

// -1, 0 or 1 as `a` is older than, the same as or newer than `b`, or null when
// either is not a version. A pre-release is older than its release, and
// `0.0.0-dev`, which is what a build from a checkout says, is older than all.
export function compareVersions(a: string, b: string): -1 | 0 | 1 | null {
  const x = parseVersion(a)
  const y = parseVersion(b)
  if (x === null || y === null) return null
  for (let i = 0; i < 3; i++) {
    const diff = (x.numbers[i] ?? 0) - (y.numbers[i] ?? 0)
    if (diff !== 0) return diff < 0 ? -1 : 1
  }
  if (x.pre === y.pre) return 0
  if (x.pre === null) return 1
  if (y.pre === null) return -1
  return x.pre < y.pre ? -1 : 1
}

// The version of the Synapse a hook program belongs to: what the `synapse`
// beside it says, else the version of the npm package it is in, which a release
// made before programs said their version still has.
async function installedVersion(hook: string, deps: IntegrationDeps): Promise<string | null> {
  const said = await deps.versionOf(join(dirname(hook), 'synapse' + EXE))
  if (said !== null) return said
  try {
    const manifest = JSON.parse(
      await readFile(join(dirname(hook), '..', 'package.json'), 'utf8'),
    ) as {
      name?: unknown
      version?: unknown
    }
    return typeof manifest.name === 'string' &&
      manifest.name.startsWith('@imunitic/synapse-') &&
      typeof manifest.version === 'string'
      ? manifest.version
      : null
  } catch {
    return null
  }
}

async function same(a: string, b: string): Promise<boolean> {
  const [x, y] = await Promise.all([realpath(a).catch(() => a), realpath(b).catch(() => b)])
  return x === y
}

async function bundled(deps: IntegrationDeps): Promise<BundledSynapse> {
  const program = await findExecutable('synapse', deps.env.PATH ?? '')
  const hook = program === null ? null : join(dirname(program), HOOK_NAME + EXE)
  return {
    version: program === null ? null : await deps.versionOf(program),
    hook: hook !== null && (await isFile(hook)) ? hook : null,
    contentRoot: await findContentRoot(deps.env),
    pipelineRoot: await findPipelineRoot(deps.env),
  }
}

async function integration(
  { harness, hook }: HarnessState,
  have: BundledSynapse,
  deps: IntegrationDeps,
): Promise<Integration> {
  if (hook === null) return { harness, state: 'absent', hook: null, version: null }
  if (!(await isFile(hook))) return { harness, state: 'broken', hook, version: null }
  const version = await installedVersion(hook, deps)
  let state: IntegrationState = 'installed'
  if (have.hook !== null) {
    const order =
      version !== null && have.version !== null ? compareVersions(version, have.version) : null
    state =
      (await same(hook, have.hook)) || order === 0 ? 'current' : order === 1 ? 'newer' : 'different'
  }
  return { harness, state, hook, version }
}

// The Synapse the app carries, and what each harness has installed.
export async function inspectIntegrations(deps: IntegrationDeps): Promise<Integrations> {
  const [have, listed] = await Promise.all([bundled(deps), listHarnesses(deps.synapse)])
  const harnesses = await Promise.all(listed.map((h) => integration(h, have, deps)))
  return { bundled: have, harnesses }
}
