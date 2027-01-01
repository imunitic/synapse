// The harnesses of the host: the parts the app has of each, how it starts and follows them, and
// what `synapse harness` says of them. This is the file that names the harnesses.

import { execFile } from 'node:child_process'
import { z } from 'zod'
import { harnessSchema } from '../../shared/calls.ts'
import type { CliResult, Harness } from '../../shared/transport.ts'
import { claudeHistory } from './claude/history.ts'
import { claudeLaunch } from './claude/launch.ts'
import { claudeModels } from './claude/models.ts'
import { claudeTracking } from './claude/tracking.ts'
import { claudeUsage } from './claude/usage.ts'
import { codexHistory } from './codex/history.ts'
import { codexLaunch } from './codex/launch.ts'
import { codexModels } from './codex/models.ts'
import { codexTracking } from './codex/tracking.ts'
import { codexUsage } from './codex/usage.ts'
import { opencodeHistory } from './opencode/history.ts'
import { opencodeLaunch } from './opencode/launch.ts'
import { opencodeModels } from './opencode/models.ts'
import { opencodeTracking } from './opencode/tracking.ts'
import { opencodeUsage } from './opencode/usage.ts'
import type { HarnessParts, HarnessRun } from './parts.ts'

const TIMEOUT_MS = 10_000

// In the order the app lists the harnesses.
export const HARNESS_PARTS: readonly HarnessParts[] = [
  {
    harness: 'Claude',
    label: 'Claude Code',
    history: claudeHistory,
    usage: claudeUsage,
    models: claudeModels,
  },
  {
    harness: 'Codex',
    label: 'Codex',
    history: codexHistory,
    usage: codexUsage,
    models: codexModels,
  },
  {
    harness: 'Opencode',
    label: 'OpenCode',
    history: opencodeHistory,
    usage: opencodeUsage,
    models: opencodeModels,
  },
]

// How each harness is started and followed.
export const HARNESS_RUNS: Readonly<Record<Harness, HarnessRun>> = {
  Claude: { ...claudeLaunch, ...claudeTracking },
  Codex: { ...codexLaunch, ...codexTracking },
  Opencode: { ...opencodeLaunch, ...opencodeTracking },
}

// The name a person knows the harness by.
export function labelOf(harness: Harness): string {
  return HARNESS_PARTS.find((parts) => parts.harness === harness)?.label ?? harness
}

// The harness a registration names.
export function harnessRegisteredAs(name: HarnessRun['registeredAs']): Harness {
  const found = harnessSchema.options.find((harness) => HARNESS_RUNS[harness].registeredAs === name)
  if (found === undefined) throw new Error(`no harness is registered as ${name}`)
  return found
}

// Runs `synapse` with these arguments. A non-zero exit is a result, not an error.
export type RunSynapse = (args: readonly string[]) => Promise<CliResult>

export interface HarnessState {
  harness: Harness
  // Synapse is installed in it.
  installed: boolean
  // The hook program its configuration names.
  hook: string | null
}

// The harnesses could not be had from `synapse`.
export class HarnessesUnlisted extends Error {}

const listSchema = z.object({
  format: z.literal('synapse-harnesses/v1'),
  harnesses: z.array(
    z.object({ name: z.string(), installed: z.boolean(), hook: z.string().nullable() }),
  ),
})

// `synapse` did not set a session up.
export class SessionNotSetUp extends Error {}

const sessionSchema = z.object({
  format: z.literal('synapse-harness-session/v1'),
  command: z.string(),
  args: z.array(z.string()),
  env: z.record(z.string(), z.string()),
  loaded: z.boolean(),
  note: z.string(),
})

// How `synapse` says to start a harness for one session.
export type HarnessSession = Omit<z.infer<typeof sessionSchema>, 'format'>

// The `synapse` on the PATH of `env`, run with `home` as the home directory.
export function systemSynapse(env: Record<string, string | undefined>, home: string): RunSynapse {
  return (args) =>
    new Promise((resolve, reject) => {
      execFile(
        'synapse',
        [...args],
        { env: { ...env, HOME: home }, timeout: TIMEOUT_MS },
        (error, stdout, stderr) => {
          if (error === null) resolve({ code: 0, stdout, stderr })
          else if (typeof error.code === 'number') resolve({ code: error.code, stdout, stderr })
          else reject(new Error(`synapse could not be run: ${error.message}`))
        },
      )
    })
}

// What `synapse` answers as JSON; it throws with the first line it said when it ends badly, as a
// usage text may follow it.
async function answerOf(synapse: RunSynapse, args: readonly string[]): Promise<unknown> {
  const { code, stdout, stderr } = await synapse(args)
  if (code !== 0) throw new Error(stderr.trim().split('\n')[0] || `it ended with ${code}`)
  return JSON.parse(stdout)
}

function reason(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Has `synapse` make, in `dir`, what a session of the harness needs.
export async function setUpSession(
  synapse: RunSynapse,
  harness: Harness,
  dir: string,
): Promise<HarnessSession> {
  try {
    const { command, args, env, loaded, note } = sessionSchema.parse(
      await answerOf(synapse, ['harness', 'session', harness, '--dir', dir, '--json']),
    )
    return { command, args, env, loaded, note }
  } catch (error) {
    throw new SessionNotSetUp(reason(error))
  }
}

// What `synapse` says of each harness, in its order. A harness this app has no name for is left
// out.
export async function listHarnesses(synapse: RunSynapse): Promise<HarnessState[]> {
  let list: z.infer<typeof listSchema>
  try {
    list = listSchema.parse(await answerOf(synapse, ['harness', 'list', '--json']))
  } catch (error) {
    throw new HarnessesUnlisted(`synapse did not list the harnesses: ${reason(error)}`)
  }
  return list.harnesses.flatMap(({ name, installed, hook }) => {
    const harness = harnessSchema.safeParse(name)
    return harness.success ? [{ harness: harness.data, installed, hook }] : []
  })
}
