// What each harness gives the app beside what `synapse harness` says of it: its history, its usage
// and its models. A harness may lack any of the three.

import type { UsageReading } from '../../shared/usage.ts'
import type { AgentCommand, AgentRun } from '../generate.ts'
import type { SessionPlan } from '../inject.ts'
import type { Access, NoteCommand } from '../note-agent.ts'
import type { Registration } from '../transcripts.ts'
import type { Harness, ModelCatalog } from '../../shared/transport.ts'
import type { HarnessHistory } from '../history/history.ts'
import type { Environment } from '../roots.ts'

// A command that was run: its exit code and what it printed.
export type RunProgram = (
  program: string,
  args: readonly string[],
  env: NodeJS.ProcessEnv,
) => Promise<{ code: number; stdout: string }>

// What a read of usage may run and look at on this machine.
export interface UsageHost {
  findProgram: (name: string) => Promise<string | null>
  // Runs a program to its end, with nothing on stdin.
  run: (
    program: string,
    args: string[],
    options: { cwd: string; timeoutMs: number },
  ) => Promise<{ code: number; stdout: string; stderr: string }>
  workDir: () => Promise<string>
  // The PATH programs are found on, for a program that is started and talked to.
  path: string
  now: () => Date
}

export interface HarnessParts {
  harness: Harness
  // The name a person knows it by.
  label: string
  history?: (environment: Environment) => HarnessHistory
  usage?: (host: UsageHost) => Promise<UsageReading>
  // The models it can be asked to use, read by running it with `env`; a list that cannot be had
  // is empty.
  models?: (run: RunProgram, env: NodeJS.ProcessEnv) => Promise<ModelCatalog>
}

// The escape sequences a program colours its output with.
// eslint-disable-next-line no-control-regex -- the escape character is what starts a colour
export const COLOUR = /\u001b\[[0-9;]*m/g

// What the command of a session that writes or reads the vault is made from.
export interface NoteAsk {
  // How the harness is started with Synapse loaded.
  plan: SessionPlan
  prompt: string
  // The folders the session writes in besides its own.
  writable: readonly string[]
  model?: string | undefined
  effort?: string | undefined
  // The session prints its events as JSON lines.
  stream: boolean
  access: Access
}

// A JSON line a session printed.
export type SessionEvent = Record<string, unknown>

export function member(value: unknown, key: string): unknown {
  return typeof value === 'object' && value !== null ? (value as SessionEvent)[key] : undefined
}

// How the app starts a harness with no terminal.
export interface HarnessLaunch {
  // A command runs only when the whole of it is allowed, so the prompt says which ones are.
  allowsOnlyListedCommands: boolean
  // Gives the synapse program its input from a file, as a command that carries the text is
  // refused.
  writesFromFiles: boolean
  // Why an effort is refused when no model is named; absent when an effort stands alone.
  effortNeedsModel?: string
  // The session that can read and answer but not change or run anything.
  answerCommand: (run: Omit<AgentRun, 'harness'>) => AgentCommand
  noteCommand: (ask: NoteAsk) => NoteCommand
  // The final text among the events of a session, '' when there is none.
  finalText: (events: readonly SessionEvent[]) => string
}

// A session of a harness in a terminal.
export interface TabSession {
  // Added to the arguments the harness is started with.
  args: string[]
  // What the conversation is known by.
  id: string
  // What the registration of the run says beside its folder and time, from the environment
  // the harness is started with.
  registration: (env: Record<string, string>) => Pick<Registration, 'sessionId' | 'home'>
}

// Where the conversation of a run is read from: a file that grows, or an export of the whole
// session that is asked for again.
export type Conversation =
  | {
      kind: 'file'
      // The file of the run, or null while there is none. `home` is the user's, and `taken`
      // are the files other runs have.
      find: (
        registration: Registration,
        home: string,
        taken: ReadonlySet<string>,
      ) => Promise<string | null>
    }
  | {
      kind: 'export'
      // The session as text, or null when it cannot be had yet.
      read: (registration: Registration, id: string) => Promise<string | null>
      // The messages that are new or changed, each as a line. `sent` is brought up to date.
      changed: (exported: string, sent: Map<string, string>) => string[]
    }

// How the app follows a harness that runs in a terminal.
export interface HarnessTracking {
  // The name a registration has for it, which is also the name of its program.
  registeredAs: Registration['harness']
  // What it sets for the programs it starts, which tells one of them that it is inside a
  // session and how to reach it.
  sessionVariables: readonly string[]
  tabSession: (resume: string | undefined) => TabSession
  // The effort and the model a run was started with, where the harness tells them.
  startedWith?: (registration: Registration, home: string) => { effort?: string; model?: string }
  conversation: Conversation
}

// Every harness has both.
export type HarnessRun = HarnessLaunch & HarnessTracking
