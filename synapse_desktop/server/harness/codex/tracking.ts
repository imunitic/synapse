// Codex in a terminal: how a session is resumed, and the rollout file its conversation is read
// from.

import { randomBytes } from 'node:crypto'
import { open, readdir, stat } from 'node:fs/promises'
import { join } from 'node:path'
import type { Registration } from '../../transcripts.ts'
import type { HarnessTracking } from '../parts.ts'
import { codexSessionFile } from './history.ts'

// A session file written a little before the registration still belongs to it.
const SLACK_MS = 2000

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

export const codexTracking: HarnessTracking = {
  registeredAs: 'codex',
  sessionVariables: [],
  // Codex names a new session itself, so a new run is known by a name of the app's own.
  tabSession: (resume) => ({
    args: resume === undefined ? [] : ['resume', resume],
    id: resume ?? `codex-${randomBytes(3).toString('hex')}`,
    registration: (env) => ({ sessionId: resume, home: env.CODEX_HOME || undefined }),
  }),
  conversation: { kind: 'file', find: codexFile },
}
