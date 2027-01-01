// OpenCode in a terminal: how a session is started or continued, and the export its conversation
// is read from, as it keeps no file to follow.

import { execFile } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { promisify } from 'node:util'
import type { Registration } from '../../transcripts.ts'
import type { HarnessTracking } from '../parts.ts'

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

export const opencodeTracking: HarnessTracking = {
  registeredAs: 'opencode',
  sessionVariables: [],
  tabSession: (resume) => {
    // A session of an id of our own, which OpenCode makes when there is none: its messages
    // are asked for by it. The same flag continues a session that is there.
    const id = resume ?? `ses_${randomBytes(10).toString('hex')}`
    return { args: ['--session', id], id, registration: () => ({ sessionId: id }) }
  },
  conversation: { kind: 'export', read: exportOpencodeSession, changed: changedMessages },
}
