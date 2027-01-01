// The usage of the harnesses, read every 5 minutes while a client watches and published on the
// `usage` topic. Nothing is read while no client is subscribed. A provider that read well once and
// then fails keeps its figures, marked `stale`. The Rust host does the same in
// `src-tauri/src/usage.rs`.

import { execFile } from 'node:child_process'
import type { UsageEvent, UsageReading } from '../shared/usage.ts'
import { loadConfig } from './config-store.ts'
import type { Environment } from './roots.ts'
import { findExecutable } from './inject.ts'
import { NO_BRAIN } from './harness-args.ts'
import type { HarnessParts, UsageHost } from './harness/parts.ts'
import { HARNESS_PARTS } from './harness/registry.ts'

export const USAGE_INTERVAL_MS = 300_000
export const USAGE_NUDGE_QUIET_MS = 30_000

// Where the readings come from and how often they are taken.
export interface UsageOptions {
  providers: Array<() => Promise<UsageReading>> // one for each harness, in their order
  intervalMs?: number // default 300_000
  nudgeQuietMs?: number // default 30_000
}

// The usage of the harnesses, as the clients watch it.
export interface Usage {
  subscribe(push: (event: UsageEvent) => void): () => void
  // Reads now, unless a read is running or the last one finished under `nudgeQuietMs` ago.
  nudge(): void
}

// Usage that is read only while somebody is subscribed.
export function createUsage(options: UsageOptions): Usage {
  const intervalMs = options.intervalMs ?? USAGE_INTERVAL_MS
  const nudgeQuietMs = options.nudgeQuietMs ?? USAGE_NUDGE_QUIET_MS
  const { providers } = options
  const subscribers = new Set<(event: UsageEvent) => void>()
  // The last reading of each provider that was `ok`, kept for when a later read fails.
  const good: (UsageReading | null)[] = providers.map(() => null)
  let last: UsageEvent | null = null
  let finishedAt = Number.NEGATIVE_INFINITY
  let reading = false
  let timer: NodeJS.Timeout | undefined

  const settled = (reading: UsageReading, index: number): UsageReading => {
    if (reading.state === 'ok') {
      good[index] = reading
      return reading
    }
    // A sign-out or an uninstall makes the kept figures meaningless.
    if (reading.state === 'not-signed-in' || reading.state === 'not-installed') good[index] = null
    const kept = good[index]
    if (reading.state !== 'unavailable' || kept == null) return reading
    return { ...kept, state: 'stale', reason: reading.reason }
  }

  async function read(): Promise<void> {
    if (reading) return
    reading = true
    try {
      const readings = await Promise.all(
        providers.map((provider, index) =>
          provider().then(
            (result) => settled(result, index),
            () => null,
          ),
        ),
      )
      last = { readings: readings.filter((r): r is UsageReading => r !== null) }
      finishedAt = Date.now()
      for (const push of [...subscribers]) push(last)
    } finally {
      reading = false
    }
  }

  return {
    subscribe(push) {
      subscribers.add(push)
      if (last !== null) push(last)
      if (Date.now() - finishedAt >= intervalMs) void read()
      if (timer === undefined) timer = setInterval(() => void read(), intervalMs)
      return () => {
        subscribers.delete(push)
        if (subscribers.size === 0 && timer !== undefined) {
          clearInterval(timer)
          timer = undefined
        }
      }
    },
    nudge() {
      if (subscribers.size === 0 || reading) return
      if (Date.now() - finishedAt < nudgeQuietMs) return
      void read()
    },
  }
}

// Runs a program with nothing on stdin, in `cwd`; rejects when it cannot be started or takes
// longer than `timeoutMs`. With `path`, that is its PATH: the one it was found on, so that what it
// starts in turn, such as `npx`, is found as well. The brain is kept out.
export function runProgram(
  program: string,
  args: string[],
  options: { cwd: string; timeoutMs: number; path?: string },
): Promise<{ code: number; stdout: string; stderr: string }> {
  return new Promise((resolve, reject) => {
    const path = options.path === undefined ? {} : { PATH: options.path }
    const env = { ...process.env, ...path, ...NO_BRAIN }
    const child = execFile(
      program,
      args,
      { cwd: options.cwd, env, timeout: options.timeoutMs, maxBuffer: 4 * 1024 * 1024 },
      (error, stdout, stderr) => {
        if (error === null) return resolve({ code: 0, stdout, stderr })
        if (error.killed) {
          return reject(new Error(`timed out after ${options.timeoutMs / 1000} seconds`))
        }
        if (typeof error.code === 'number') return resolve({ code: error.code, stdout, stderr })
        reject(error)
      },
    )
    child.stdin?.end()
  })
}

// The providers as they read this machine: programs on the host's PATH, run in the work
// directory, or the home folder when none is set.
export function systemProviders(
  environment: Environment,
  configFile: string,
  harnesses: readonly HarnessParts[] = HARNESS_PARTS,
): UsageOptions['providers'] {
  const path = environment.env.PATH ?? ''
  const host: UsageHost = {
    findProgram: (name) => findExecutable(name, path),
    // A program is run with the PATH it was found on.
    run: (program, args, options) => runProgram(program, args, { ...options, path }),
    workDir: async () => {
      try {
        const { workDir } = await loadConfig(configFile, environment)
        return workDir ?? environment.home
      } catch {
        return environment.home
      }
    },
    path,
    now: () => new Date(),
  }
  return harnesses.flatMap(({ usage }) => (usage ? [() => usage(host)] : []))
}
