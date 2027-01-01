// The models a harness can be asked to use, read from the harness itself. Each harness says how in
// its module under `harness/`.

import { execFile } from 'node:child_process'
import { tmpdir } from 'node:os'
import type { Harness, ModelCatalog } from '../shared/transport.ts'
import { combinedPath, loginShellPath } from './doctor.ts'
import { NO_BRAIN } from './harness-args.ts'
import type { HarnessParts, RunProgram } from './harness/parts.ts'
import { HARNESS_PARTS } from './harness/registry.ts'

const LOOK_MS = 20_000
const MAX_BYTES = 4 * 1024 * 1024

// The session runs in an empty folder, so that the settings of no project are read into it.
const defaultRun: RunProgram = (program, args, env) =>
  new Promise((resolve) => {
    execFile(
      program,
      [...args],
      { env, cwd: tmpdir(), timeout: LOOK_MS, maxBuffer: MAX_BYTES },
      (error, stdout) => {
        resolve({
          code: error === null ? 0 : typeof error.code === 'number' ? error.code : 1,
          stdout,
        })
      },
    )
  })

// What reading the models of a harness runs and looks at.
export interface ModelDeps {
  env?: NodeJS.ProcessEnv
  platform?: NodeJS.Platform
  run?: RunProgram
  // The PATH of the login shell, as the doctor finds it.
  loginPath?: () => Promise<string | null>
  harnesses?: readonly HarnessParts[]
}

// The models of a harness, read from it now. A list that could not be read is empty and says what
// to do, so that a person can type a name. Nothing is run for a harness that lists no models.
export async function readModels(harness: Harness, deps: ModelDeps = {}): Promise<ModelCatalog> {
  const parts = (deps.harnesses ?? HARNESS_PARTS).find((h) => h.harness === harness)
  const unlisted: ModelCatalog = {
    models: [],
    readAt: null,
    note: `${parts?.label ?? harness} could not list its models. Type a name instead.`,
  }
  if (parts?.models === undefined) return unlisted
  const env = deps.env ?? process.env
  const login = await (
    deps.loginPath ?? (() => loginShellPath(env, deps.platform ?? process.platform))
  )()
  // This host's PATH first, then the login shell's, for a harness only it can find.
  const where = { ...env, PATH: combinedPath(env.PATH, login), ...NO_BRAIN }
  const catalog = await parts.models(deps.run ?? defaultRun, where)
  if (catalog.models.length > 0) return catalog
  return { ...unlisted, note: catalog.note ?? unlisted.note }
}
