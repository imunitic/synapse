// The code indexes of the repositories a page shows: how each stands, and bringing one up to date.
// What an index holds is read through `cli`; only a refresh, which may take minutes, is started here.

import { spawn, type ChildProcess } from 'node:child_process'
import { realpath } from 'node:fs/promises'
import { z } from 'zod'
import { HostError } from '../shared/dispatch.ts'
import type { AppConfig, CodeIndexState } from '../shared/transport.ts'
import { repositoryRoot } from './changes.ts'
import { cliEnvironment, type CliRunner } from './cli.ts'
import { killTree } from './runs.ts'

// The end of what a refresh prints on standard error, which says why it failed.
const MAX_STDERR_CHARS = 16 * 1024

// What `synapse index list --json` says of an index, as far as it is used here.
const listSchema = z.array(
  z.object({
    namespace: z.string(),
    root: z.string(),
    built: z.string(),
    head: z.string(),
    state: z.string(),
  }),
)

interface Entry {
  namespace: string
  state: 'current' | 'behind'
  stamp: string
}

// The code indexes of the repositories the app looks at, and the refreshes it runs.
export interface CodeIndexes {
  // How the index of each folder's repository stands, in the order asked.
  states(
    folders: readonly string[],
    runCli: CliRunner,
    config: AppConfig,
  ): Promise<CodeIndexState[]>
  // Starts a refresh of the index of the folder's repository, unless one runs, and does not wait.
  refresh(folder: string, env: NodeJS.ProcessEnv, config: AppConfig): Promise<void>
}

// The real path of the top folder of the repository the folder is in, or null when it is in none.
async function topFolder(folder: string): Promise<string | null> {
  try {
    return await realpath(await repositoryRoot(folder))
  } catch (error) {
    if (error instanceof HostError && error.code === 'not_found') return null
    throw error
  }
}

// The indexes that can be read, by the real path of their checkout. One that is `gone` is of
// another branch than the one checked out there, and of one that is `unknown` nothing is known.
async function readableIndexes(runCli: CliRunner, config: AppConfig): Promise<Map<string, Entry>> {
  const failed = (why: string) =>
    new HostError('unavailable', `the code indexes could not be listed: ${why}`)
  const listed = await runCli({
    binary: 'synapse',
    args: ['index', 'list', '--json'],
    config,
  }).catch((error: unknown) => {
    throw failed(error instanceof Error ? error.message : String(error))
  })
  if (listed.code !== 0) throw failed(lastLine(listed.stderr) ?? `exit code ${listed.code}`)
  let entries: z.infer<typeof listSchema>
  try {
    entries = listSchema.parse(JSON.parse(listed.stdout))
  } catch {
    throw failed('the answer is not the expected JSON')
  }
  const found = new Map<string, Entry>()
  for (const { namespace, root, built, head, state } of entries) {
    if (state !== 'current' && state !== 'behind') continue
    const real = await realpath(root).catch(() => null)
    if (real !== null && !found.has(real))
      found.set(real, { namespace, state, stamp: `${built} ${head}` })
  }
  return found
}

function lastLine(text: string): string | null {
  return text.trim().split(/\r?\n/).at(-1)?.trim() || null
}

// The code indexes as one host keeps them, with no refresh running yet.
export function createCodeIndexes(): CodeIndexes {
  // By the real path of the repository's top folder: the refreshes that run, and why the last one
  // failed.
  const running = new Map<string, ChildProcess>()
  const failures = new Map<string, string>()

  function start(top: string, env: NodeJS.ProcessEnv): void {
    const child = spawn('synapse', ['index', 'refresh', '--repo', top], {
      env,
      stdio: ['ignore', 'ignore', 'pipe'],
      // Its own process group, so that the whole tree ends with the host.
      detached: process.platform !== 'win32',
    })
    running.set(top, child)
    failures.delete(top)
    const endWithHost = () => killTree(child)
    process.once('exit', endWithHost)

    let stderr = ''
    child.stderr.on('data', (chunk: Buffer) => {
      stderr = (stderr + chunk.toString()).slice(-MAX_STDERR_CHARS)
    })
    // `failure` is null when it ended well. A program that cannot be started may give both events.
    const end = (failure: string | null) => {
      if (running.get(top) !== child) return
      running.delete(top)
      process.off('exit', endWithHost)
      if (failure !== null) failures.set(top, failure)
    }
    child.on('error', (error) => end(`synapse could not be run: ${error.message}`))
    child.on('close', (code) => {
      const how = code === null ? 'a signal' : `exit code ${code}`
      end(code === 0 ? null : (lastLine(stderr) ?? `synapse index refresh ended with ${how}`))
    })
  }

  return {
    async states(folders, runCli, config) {
      const tops = await Promise.all(folders.map(topFolder))
      // Looked at before the list is read: a refresh that ends meanwhile may not be in the list.
      const refreshing = new Set(running.keys())
      const indexes = tops.some((top) => top !== null)
        ? await readableIndexes(runCli, config)
        : new Map<string, Entry>()
      return folders.map((folder, at) => {
        const root = tops[at] ?? null
        if (root === null) {
          return { folder, state: 'none', namespace: null, stamp: null, root: null, error: null }
        }
        const entry = indexes.get(root)
        const namespace = entry?.namespace ?? null
        const stamp = entry?.stamp ?? null
        if (refreshing.has(root) || running.has(root)) {
          return { folder, state: 'running', namespace, stamp, root, error: null }
        }
        // An index that is current again, whoever refreshed it, leaves nothing to say of a failure.
        if (entry?.state === 'current') failures.delete(root)
        const error = failures.get(root) ?? null
        const state = entry?.state ?? (error === null ? 'missing' : 'failed')
        return { folder, state, namespace, stamp, root, error }
      })
    },

    async refresh(folder, env, config) {
      const top = await topFolder(folder)
      if (top === null) {
        throw new HostError('bad_request', 'the folder is not in a git repository')
      }
      if (!running.has(top)) start(top, cliEnvironment(env, config))
    },
  }
}
