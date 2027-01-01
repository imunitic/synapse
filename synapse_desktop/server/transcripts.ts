// Following the conversation of a harness that runs in a terminal: its session
// file grows as the session goes, and what is appended is passed on. A run is
// made known by a registration, one small JSON file in a folder of the
// terminal's own, which a wrapper command or this server writes when it starts
// the harness.

import { open, readFile, readdir, stat } from 'node:fs/promises'
import { join } from 'node:path'
import { z } from 'zod'
import type { Harness } from '../shared/transport.ts'
import type { Conversation } from './harness/parts.ts'
import { HARNESS_RUNS, harnessRegisteredAs } from './harness/registry.ts'

// A conversation of a harness that is being followed.
export interface Source {
  id: string
  harness: Harness
  cwd: string
  // The effort the session was started with, when it is known.
  effort?: string
  // The model the session was started with, when it is known.
  model?: string
}

// What following the conversations tells.
export interface TranscriptEvents {
  onSource(source: Source): void
  // Complete lines of a session file, in order, as they were appended.
  onLines(id: string, lines: string[]): void
}

const registrationSchema = z.object({
  harness: z.enum(['claude', 'codex', 'opencode']),
  // Claude: the id the run was started or resumed with, which names its file; none for a
  // session resumed without its id. Codex: the id of a resumed session. OpenCode: the id of
  // the session it was started with, which `opencode session export` takes.
  sessionId: z.string().optional(),
  cwd: z.string(),
  // Where the harness keeps its files: the folder of Claude, the home of Codex.
  configDir: z.string().optional(),
  home: z.string().optional(),
  // Claude: the effort the run was started with, from its `--effort` or `CLAUDE_CODE_EFFORT_LEVEL`.
  effort: z.string().optional(),
  // Claude: the model the run was started with, from its `--model` or `ANTHROPIC_MODEL`.
  model: z.string().optional(),
  // Epoch milliseconds.
  startedAt: z.number(),
})

// What a run in a terminal writes down so that its conversation can be found.
export type Registration = z.infer<typeof registrationSchema>

// Follows the conversations registered in a folder.
export interface Watcher {
  // Looks at the folder and at the files once.
  poll(): Promise<void>
  // Adds a run that is known by the server and not by a file.
  register(id: string, registration: Registration): void
  stop(): void
}

interface Follow {
  id: string
  registration: Registration
  harness: Harness
  file: string | null
  offset: number
  // The part of a last line that is not finished.
  partial: string
  // For a session that is exported: each message as it was last sent, by its id, and when
  // the session was last exported.
  sent: Map<string, string>
  exportedAt: number
}

const MAX_LINES = 200
const MAX_CHARS = 512 * 1024

// New complete lines of the file after `offset`, and where the next read starts.
async function readMore(file: string, follow: Follow): Promise<{ lines: string[]; size: number }> {
  const info = await stat(file)
  if (info.size < follow.offset) {
    // The file is shorter than it was: it was replaced, and is read from its start.
    follow.offset = 0
    follow.partial = ''
  }
  if (info.size === follow.offset) return { lines: [], size: info.size }
  const handle = await open(file, 'r')
  try {
    const buffer = Buffer.alloc(info.size - follow.offset)
    await handle.read(buffer, 0, buffer.length, follow.offset)
    const text = follow.partial + buffer.toString('utf8')
    const parts = text.split('\n')
    follow.partial = parts.pop() ?? ''
    return { lines: parts.filter((line) => line.trim() !== ''), size: info.size }
  } finally {
    await handle.close()
  }
}

function batches(lines: readonly string[]): string[][] {
  const result: string[][] = []
  let current: string[] = []
  let chars = 0
  for (const line of lines) {
    if (current.length > 0 && (current.length >= MAX_LINES || chars + line.length > MAX_CHARS)) {
      result.push(current)
      current = []
      chars = 0
    }
    current.push(line)
    chars += line.length
  }
  if (current.length > 0) result.push(current)
  return result
}

// Starts following the conversations registered in `dir`.
export function watchTranscripts(options: {
  // The folder the registrations are written in.
  dir: string
  // The home folder of the user, where harnesses keep what a registration does not name.
  home: string
  events: TranscriptEvents
  intervalMs?: number
  // How an exported session is read, in place of its harness's own way, and how often it is:
  // it is a program to run, not a file.
  exportSession?: (registration: Registration, id: string) => Promise<string | null>
  exportEveryMs?: number
}): Watcher {
  const follows: Follow[] = []
  const seen = new Set<string>()
  let running = false
  let stopped = false

  function add(id: string, registration: Registration) {
    const harness = harnessRegisteredAs(registration.harness)
    follows.push({
      id,
      registration,
      harness,
      file: null,
      offset: 0,
      partial: '',
      sent: new Map(),
      exportedAt: 0,
    })
    const start = HARNESS_RUNS[harness].startedWith?.(registration, options.home)
    options.events.onSource({ id, harness, cwd: registration.cwd, ...start })
  }

  async function readRegistrations() {
    for (const name of await readdir(options.dir).catch(() => [])) {
      if (!name.endsWith('.json') || name.startsWith('.') || seen.has(name)) continue
      seen.add(name)
      try {
        const registration = registrationSchema.parse(
          JSON.parse(await readFile(join(options.dir, name), 'utf8')),
        )
        add(registration.sessionId ?? name.slice(0, -'.json'.length), registration)
      } catch {
        // A file that is not a registration says nothing.
      }
    }
  }

  // The messages of an exported session that are new or have changed since the last look,
  // which is taken no more often than the export can be run.
  async function pollExport(
    follow: Follow,
    conversation: Extract<Conversation, { kind: 'export' }>,
  ) {
    const now = Date.now()
    if (now - follow.exportedAt < (options.exportEveryMs ?? 1000)) return
    follow.exportedAt = now
    const sessionId = follow.registration.sessionId
    if (sessionId === undefined) return
    const exported = await (options.exportSession ?? conversation.read)(
      follow.registration,
      sessionId,
    )
    if (exported === null || stopped) return
    const lines = conversation.changed(exported, follow.sent)
    for (const batch of batches(lines)) options.events.onLines(follow.id, batch)
  }

  async function poll() {
    if (running || stopped) return
    running = true
    try {
      await readRegistrations()
      for (const follow of follows) {
        if (stopped) return
        const { conversation } = HARNESS_RUNS[follow.harness]
        if (conversation.kind === 'export') {
          await pollExport(follow, conversation)
          continue
        }
        if (follow.file === null) {
          const taken = new Set(follows.flatMap((f) => (f.file === null ? [] : [f.file])))
          follow.file = await conversation.find(follow.registration, options.home, taken)
          if (follow.file === null) continue
        }
        const read = await readMore(follow.file, follow).catch(() => null)
        if (read === null) continue
        // The offset is where this read ended, the part of a line that is not finished apart.
        follow.offset = read.size
        const { lines } = read
        if (lines.length === 0) continue
        for (const batch of batches(lines)) options.events.onLines(follow.id, batch)
      }
    } finally {
      running = false
    }
  }

  const timer = setInterval(() => void poll(), options.intervalMs ?? 300)
  return {
    poll,
    register: (id, registration) => add(id, registration),
    stop: () => {
      stopped = true
      clearInterval(timer)
    },
  }
}
