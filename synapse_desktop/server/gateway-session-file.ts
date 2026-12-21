// File persistence for gateway logins, so that they survive a restart.
// The file holds only what `StoredSession` describes: a token's SHA-256
// digest, never the token. It is replaced as a whole and readable only by
// the gateway's user. A missing, unreadable or damaged file means no logins;
// a failed write is logged without details and never breaks sign-in.
import { chmodSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import type { SessionPersistence, StoredSession } from './gateway-sessions.ts'

export function createSessionFile(path: string): SessionPersistence {
  let lastWarningAt = Number.NEGATIVE_INFINITY
  return {
    load(): readonly unknown[] {
      try {
        const value: unknown = JSON.parse(readFileSync(path, 'utf8'))
        if (!value || typeof value !== 'object' || Array.isArray(value)) return []
        const { version, sessions } = value as { version?: unknown; sessions?: unknown }
        return version === 1 && Array.isArray(sessions) ? sessions : []
      } catch {
        return []
      }
    },
    save(sessions: readonly StoredSession[]): void {
      const temporary = `${path}.${process.pid}.tmp`
      try {
        writeFileSync(temporary, JSON.stringify({ version: 1, sessions }), { mode: 0o600 })
        chmodSync(temporary, 0o600)
        renameSync(temporary, path)
      } catch {
        const time = Date.now()
        if (time - lastWarningAt >= 60_000) {
          lastWarningAt = time
          console.error('Synapse gateway: could not save logins; they will not survive a restart')
        }
      }
    },
  }
}
