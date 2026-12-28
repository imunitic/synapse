// Follows what happens in the brain for the clients that subscribe to the `brain` topic. One
// `synapse brain log --follow` runs for the whole host, from the first subscriber to the last.

import { spawn, type ChildProcess } from 'node:child_process'
import { once } from 'node:events'
import { brainEventSchema, type BrainMessage } from '../shared/brain.ts'
import { cliEnvironment } from './cli.ts'
import { loadConfig } from './config-store.ts'
import type { Environment } from './roots.ts'

type Push = (message: BrainMessage) => void

// The one reader of the brain's log that all clients of a host share.
export interface BrainFollower {
  subscribe(push: Push): () => void
  // Ends the command for good, when the host ends.
  stop(): void
}

// How the brain's log is read and when it is started again.
export interface BrainFollowerOptions {
  // Starts the command, which prints what happened from `since` on and then goes on.
  start: (since: string) => Promise<ChildProcess>
  // What the command is started with, to see a change of it.
  settings: () => Promise<string>
  // How long to wait after the command ended, doubled after each end up to the longest.
  firstPauseMs?: number
  longestPauseMs?: number
  // How often the settings are looked at.
  relookMs?: number
}

// Now in UTC, as `--since` takes it. Without the fractions it is a little earlier, never later.
function thisSecond(): string {
  return new Date().toISOString().replace(/\.\d+Z$/, 'Z')
}

// The event of a line of the log, or null when it is none.
function eventOf(line: string): BrainMessage | null {
  try {
    return brainEventSchema.safeParse(JSON.parse(line)).data ?? null
  } catch {
    return null
  }
}

// A follower that runs the command only while it has a subscriber, and starts it again after it
// ends or its settings change.
export function createBrainFollower(options: BrainFollowerOptions): BrainFollower {
  const firstPauseMs = options.firstPauseMs ?? 1000
  const longestPauseMs = options.longestPauseMs ?? 60_000
  const relookMs = options.relookMs ?? 10_000

  const subscribers = new Set<Push>()
  let stopped = false
  let child: ChildProcess | null = null
  let startedWith: string | null = null
  let since = ''
  let pauseMs = firstPauseMs
  let pause: NodeJS.Timeout | undefined
  let relook: NodeJS.Timeout | undefined
  // Counts the starts and ends, so that what belongs to an earlier one is let go.
  let turn = 0

  const tell = (message: BrainMessage) => {
    for (const push of [...subscribers]) push(message)
  }

  // Ends what runs or waits to run.
  const halt = () => {
    turn++
    clearTimeout(pause)
    child?.kill()
    child = null
  }

  const startAfterPause = () => {
    turn++
    child = null
    pause = setTimeout(() => void launch(true), pauseMs)
    pauseMs = Math.min(pauseMs * 2, longestPauseMs)
  }

  const listen = (started: ChildProcess) => {
    const mine = turn
    const startedAt = Date.now()
    const ended = () => {
      if (mine !== turn) return
      since = thisSecond()
      if (Date.now() - startedAt > longestPauseMs) pauseMs = firstPauseMs
      startAfterPause()
    }
    started.on('error', ended)
    started.on('close', ended)

    let rest = ''
    started.stdout?.setEncoding('utf8')
    started.stdout?.on('data', (chunk: string) => {
      if (mine !== turn) return
      const lines = (rest + chunk).split('\n')
      rest = lines.pop() ?? ''
      for (const line of lines) {
        const event = eventOf(line)
        if (event !== null) tell(event)
      }
    })
  }

  async function launch(again: boolean): Promise<void> {
    const mine = ++turn
    try {
      startedWith = null
      const settings = await options.settings()
      if (mine !== turn) return
      startedWith = settings
      const started = await options.start(since)
      if (mine !== turn) {
        started.on('error', () => undefined)
        started.kill()
        return
      }
      child = started
    } catch {
      // Nothing ran, so the next start still begins at the time of this one.
      if (mine === turn) startAfterPause()
      return
    }
    listen(child)
    if (again) tell({ began: true })
  }

  const look = async () => {
    const before = turn
    let settings: string
    try {
      settings = await options.settings()
    } catch {
      return
    }
    if (before !== turn || settings === startedWith) return
    if (child !== null) since = thisSecond()
    halt()
    pauseMs = firstPauseMs
    void launch(true)
  }

  const end = () => {
    clearInterval(relook)
    halt()
  }

  return {
    subscribe(push) {
      if (stopped) return () => undefined
      subscribers.add(push)
      if (subscribers.size === 1) {
        since = thisSecond()
        pauseMs = firstPauseMs
        relook = setInterval(() => void look(), relookMs)
        void launch(false)
      }
      push({ began: true })
      return () => {
        if (subscribers.delete(push) && subscribers.size === 0) end()
      }
    },
    stop() {
      stopped = true
      subscribers.clear()
      end()
    },
  }
}

// The follower of this machine: `synapse` on the host's PATH, with the work directory and the
// variables of the app's configuration.
export function systemBrainFollower(environment: Environment, configFile: string): BrainFollower {
  return createBrainFollower({
    async start(since) {
      const config = await loadConfig(configFile, environment)
      const child = spawn(
        'synapse',
        ['brain', 'log', '--follow', '--format', 'json', '--since', since],
        { env: cliEnvironment(process.env, config), stdio: ['ignore', 'pipe', 'ignore'] },
      )
      // Fails when the program cannot be started.
      await once(child, 'spawn')
      return child
    },
    async settings() {
      const { workDir, env } = await loadConfig(configFile, environment)
      return JSON.stringify([workDir, env])
    },
  })
}
