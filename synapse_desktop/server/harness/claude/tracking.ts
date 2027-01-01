// Claude Code in a terminal: how a session is started or resumed, and the file its conversation
// is read from.

import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { open, readdir, stat } from 'node:fs/promises'
import { join } from 'node:path'
import type { Registration } from '../../transcripts.ts'
import type { HarnessTracking } from '../parts.ts'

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

export const claudeTracking: HarnessTracking = {
  registeredAs: 'claude',
  sessionVariables: [
    'CLAUDECODE',
    'CLAUDE_CODE_CHILD_SESSION',
    'CLAUDE_CODE_SESSION_ID',
    'CLAUDE_CODE_SESSION_ATTENDED',
    'CLAUDE_CODE_MESSAGING_SOCKET',
    'CLAUDE_CODE_MESSAGING_TOKEN',
    'CLAUDE_CODE_ENTRYPOINT',
    'CLAUDE_CODE_EXECPATH',
    'CLAUDE_PID',
  ],
  tabSession: (resume) => {
    // A session of a name of our own, so that its file is known before it exists; a session that
    // is resumed has its own, and its file is the one that grows.
    const id = resume ?? randomUUID()
    return {
      args: [resume === undefined ? '--session-id' : '--resume', id],
      id,
      registration: () => ({ sessionId: id }),
    }
  },
  startedWith: claudeStart,
  conversation: {
    kind: 'file',
    find: (registration, home, taken) =>
      registration.sessionId !== undefined
        ? claudeFile(registration, home)
        : resumedClaudeFile(registration, home, taken),
  },
}
