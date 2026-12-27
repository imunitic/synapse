// Following the conversation of a harness that runs in a terminal: its session
// file grows as the session goes, and what is appended is passed on. A run is
// made known by a registration, one small JSON file in a folder of the
// terminal's own, which a wrapper command or this server writes when it starts
// the harness.

import { execFile } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { open, readFile, readdir, stat } from 'node:fs/promises'
import { join } from 'node:path'
import { promisify } from 'node:util'
import { z } from 'zod'
import { codexSessionFile } from './history/codex.ts'

// A conversation of a harness that is being followed.
export interface Source {
  id: string
  harness: 'Claude' | 'Codex' | 'Opencode'
  cwd: string
  // The effort a Claude session was started with, when it is known.
  effort?: string
  // The model a Claude session was started with, when it is known.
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
  file: string | null
  offset: number
  // The part of a last line that is not finished.
  partial: string
  // OpenCode keeps no file to follow. Each message as it was last sent, by its id, and when
  // the session was last exported.
  sent: Map<string, string>
  exportedAt: number
}

const MAX_LINES = 200
const MAX_CHARS = 512 * 1024
// A session file written a little before the registration still belongs to it.
const SLACK_MS = 2000

async function isFile(path: string): Promise<boolean> {
  return (await stat(path).catch(() => null))?.isFile() ?? false
}

// The file of a Claude session: `<config>/projects/<folder of the project>/<id>.jsonl`,
// in whichever folder it is.
async function claudeFile(registration: Registration, defaultHome: string): Promise<string | null> {
  const id = registration.sessionId
  if (id === undefined) return null
  const projects = join(registration.configDir ?? join(defaultHome, '.claude'), 'projects')
  for (const folder of await readdir(projects).catch(() => [])) {
    const file = join(projects, folder, `${id}.jsonl`)
    if (await isFile(file)) return file
  }
  return null
}

// The `settings.json` in a Claude run's folder of Claude; an empty one when it cannot be read.
function claudeSettings(registration: Registration, defaultHome: string): Record<string, unknown> {
  const settings = join(registration.configDir ?? join(defaultHome, '.claude'), 'settings.json')
  try {
    const value: unknown = JSON.parse(readFileSync(settings, 'utf8'))
    return typeof value === 'object' && value !== null ? (value as Record<string, unknown>) : {}
  } catch {
    return {}
  }
}

// The effort and the model a Claude run was started with: the ones its registration names, else
// `effortLevel` and `model` of the `settings.json` in its folder of Claude, else none. The file is
// only read when the registration lacks one of them.
function claudeStart(
  registration: Registration,
  defaultHome: string,
): { effort?: string; model?: string } {
  let { effort, model } = registration
  if (effort === undefined || model === undefined) {
    const settings = claudeSettings(registration, defaultHome)
    if (effort === undefined && typeof settings.effortLevel === 'string') {
      effort = settings.effortLevel
    }
    if (model === undefined && typeof settings.model === 'string') model = settings.model
  }
  return {
    ...(effort === undefined ? {} : { effort }),
    ...(model === undefined ? {} : { model }),
  }
}

// How much of the end of a session file is read to see the folder its last lines were written in.
const TAIL_BYTES = 256 * 1024

// Whether a line near the end of the file was written by a run in `cwd`.
async function writtenIn(path: string, cwd: string): Promise<boolean> {
  const handle = await open(path, 'r').catch(() => null)
  if (handle === null) return false
  try {
    const { size } = await handle.stat()
    const start = Math.max(0, size - TAIL_BYTES)
    const buffer = Buffer.alloc(size - start)
    const { bytesRead } = await handle.read(buffer, 0, buffer.length, start)
    return buffer
      .toString('utf8', 0, bytesRead)
      .split('\n')
      .reverse()
      .some((line) => {
        try {
          return (JSON.parse(line) as { cwd?: unknown } | null)?.cwd === cwd
        } catch {
          return false
        }
      })
  } finally {
    await handle.close()
  }
}

// The file of a Claude session resumed without its id (`--continue`, the picker, a name): of
// the session files of every project, one written to since the run started, that no other run
// here has, and whose last lines were written in the run's folder. The newest of them, when
// there are more.
async function resumedClaudeFile(
  registration: Registration,
  defaultHome: string,
  taken: ReadonlySet<string>,
): Promise<string | null> {
  const projects = join(registration.configDir ?? join(defaultHome, '.claude'), 'projects')
  const found: { file: string; time: number }[] = []
  for (const folder of await readdir(projects).catch(() => [])) {
    for (const name of await readdir(join(projects, folder)).catch(() => [])) {
      if (!name.endsWith('.jsonl')) continue
      const file = join(projects, folder, name)
      if (taken.has(file)) continue
      const info = await stat(file).catch(() => null)
      if (info === null || !info.isFile() || info.mtimeMs < registration.startedAt - SLACK_MS) {
        continue
      }
      if (await writtenIn(file, registration.cwd)) found.push({ file, time: info.mtimeMs })
    }
  }
  return found.sort((a, b) => b.time - a.time)[0]?.file ?? null
}

async function firstLine(path: string): Promise<string> {
  const handle = await open(path, 'r')
  try {
    const buffer = Buffer.alloc(64 * 1024)
    const { bytesRead } = await handle.read(buffer, 0, buffer.length, 0)
    return buffer.toString('utf8', 0, bytesRead).split('\n')[0] ?? ''
  } finally {
    await handle.close()
  }
}

// The newest day folders of the sessions of a Codex home, as paths.
async function recentDays(sessions: string): Promise<string[]> {
  const days: string[] = []
  const sorted = async (dir: string) =>
    (await readdir(dir).catch(() => []))
      .filter((n) => /^\d+$/.test(n))
      .sort()
      .reverse()
  for (const year of await sorted(sessions)) {
    for (const month of await sorted(join(sessions, year))) {
      for (const day of await sorted(join(sessions, year, month))) {
        days.push(join(sessions, year, month, day))
        if (days.length >= 3) return days
      }
    }
  }
  return days
}

// Find a resumed session by id. A new session is found by where and when the run started.
async function codexFile(
  registration: Registration,
  defaultHome: string,
  taken: ReadonlySet<string>,
): Promise<string | null> {
  const sessions = join(registration.home ?? join(defaultHome, '.codex'), 'sessions')
  if (registration.sessionId !== undefined)
    return codexSessionFile(sessions, registration.sessionId)
  const found: { file: string; time: number }[] = []
  for (const day of await recentDays(sessions)) {
    for (const name of await readdir(day).catch(() => [])) {
      if (!name.startsWith('rollout-') || !name.endsWith('.jsonl')) continue
      const file = join(day, name)
      if (taken.has(file)) continue
      const info = await stat(file).catch(() => null)
      if (info === null || info.mtimeMs < registration.startedAt - SLACK_MS) continue
      try {
        const meta = JSON.parse(await firstLine(file)) as { payload?: { cwd?: unknown } }
        if (meta.payload?.cwd === registration.cwd) found.push({ file, time: info.birthtimeMs })
      } catch {
        // A file that is not begun is looked at again.
      }
    }
  }
  return found.sort((a, b) => a.time - b.time)[0]?.file ?? null
}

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

const exportFile = promisify(execFile)

// The session of OpenCode as JSON, or null when it cannot be exported, as before its first
// message, when it is not there yet.
export async function exportOpencodeSession(
  registration: Registration,
  id: string,
): Promise<string | null> {
  try {
    const { stdout } = await exportFile('opencode', ['session', 'export', id, '--standalone'], {
      cwd: registration.cwd,
      timeout: 15_000,
      maxBuffer: 64 * 1024 * 1024,
    })
    return stdout
  } catch {
    return null
  }
}

// The messages of an exported session that are new, or are not as they were when they were
// last sent, each as a line. `sent` is brought up to date.
export function changedMessages(exported: string, sent: Map<string, string>): string[] {
  let messages: unknown
  try {
    messages = (JSON.parse(exported) as { messages?: unknown }).messages
  } catch {
    return []
  }
  if (!Array.isArray(messages)) return []
  const lines: string[] = []
  for (const message of messages) {
    const id = (message as { id?: unknown } | null)?.id
    if (typeof id !== 'string') continue
    const line = JSON.stringify(message)
    if (sent.get(id) === line) continue
    sent.set(id, line)
    lines.push(line)
  }
  return lines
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
  // How an OpenCode session is read, and how often it is: it is a program to run, not a file.
  exportSession?: (registration: Registration, id: string) => Promise<string | null>
  exportEveryMs?: number
}): Watcher {
  const follows: Follow[] = []
  const seen = new Set<string>()
  let running = false
  let stopped = false

  function add(id: string, registration: Registration) {
    follows.push({
      id,
      registration,
      file: null,
      offset: 0,
      partial: '',
      sent: new Map(),
      exportedAt: 0,
    })
    const start = registration.harness === 'claude' ? claudeStart(registration, options.home) : {}
    options.events.onSource({
      id,
      harness: { claude: 'Claude', codex: 'Codex', opencode: 'Opencode' }[registration.harness] as
        'Claude' | 'Codex' | 'Opencode',
      cwd: registration.cwd,
      ...start,
    })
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

  // The messages of an OpenCode session that are new or have changed since the last look,
  // which is taken no more often than the export can be run.
  async function pollOpencode(follow: Follow) {
    const now = Date.now()
    if (now - follow.exportedAt < (options.exportEveryMs ?? 1000)) return
    follow.exportedAt = now
    const sessionId = follow.registration.sessionId
    if (sessionId === undefined) return
    const exported = await (options.exportSession ?? exportOpencodeSession)(
      follow.registration,
      sessionId,
    )
    if (exported === null || stopped) return
    const lines = changedMessages(exported, follow.sent)
    for (const batch of batches(lines)) options.events.onLines(follow.id, batch)
  }

  async function poll() {
    if (running || stopped) return
    running = true
    try {
      await readRegistrations()
      for (const follow of follows) {
        if (stopped) return
        if (follow.registration.harness === 'opencode') {
          await pollOpencode(follow)
          continue
        }
        if (follow.file === null) {
          const taken = new Set(follows.flatMap((f) => (f.file === null ? [] : [f.file])))
          follow.file =
            follow.registration.harness !== 'claude'
              ? await codexFile(follow.registration, options.home, taken)
              : follow.registration.sessionId !== undefined
                ? await claudeFile(follow.registration, options.home)
                : await resumedClaudeFile(follow.registration, options.home, taken)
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
