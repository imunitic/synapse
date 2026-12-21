// Opaque browser sessions for the private PWA gateway.
// The localhost Node/Tauri hosts never use this module.
//
// A login ends after a period without activity (idle limit) and, whatever the
// activity, a fixed time after sign-in (total limit). Only `touch`, called for
// real use reported by the app, extends the idle limit, and never past the
// total limit. Logins can be persisted through `persistence` so that they
// survive a gateway restart; the store keeps only a token's SHA-256 digest.
// It is a store for a single gateway process, not for several replicas.
import { createHash, randomBytes } from 'node:crypto'
import type { IncomingMessage } from 'node:http'
import type { GatewaySession } from './gateway.ts'

export const SESSION_COOKIE = 'synapse_session'

const HOUR = 60 * 60 * 1000
const DAY = 24 * HOUR

export interface SessionLimits {
  readonly idleMs: number
  readonly absoluteMs: number
}
export interface SessionPolicy {
  readonly standard: SessionLimits
  readonly remembered: SessionLimits
}

export const DEFAULT_SESSION_POLICY: SessionPolicy = {
  standard: { idleMs: 24 * HOUR, absoluteMs: 30 * DAY },
  remembered: { idleMs: 30 * DAY, absoluteMs: 90 * DAY },
}

// What a persisted login holds. Never the token itself.
export interface StoredSession {
  readonly tokenDigest: string
  readonly userId: string
  readonly sessionId: string
  readonly remembered: boolean
  readonly createdAt: number
  readonly lastActiveAt: number
  readonly credentialFingerprint: string
}

export interface SessionPersistence {
  // Logins saved earlier; an empty list when there are none or they are unreadable.
  load(): readonly unknown[]
  // Replaces every saved login. Must not throw.
  save(sessions: readonly StoredSession[]): void
}

export interface SessionStoreOptions {
  readonly now?: () => number
  readonly policy?: SessionPolicy
  readonly maxSessions?: number
  readonly maxSessionsPerUser?: number
  readonly persistence?: SessionPersistence
  // The current credential fingerprint of an account, or null when the
  // account no longer exists. A login whose fingerprint differs, because the
  // password changed, is dropped when loaded. Defaults to '' for every user.
  readonly credentialFingerprint?: (userId: string) => string | null
}

export interface IssuedSession {
  readonly token: string
  readonly session: GatewaySession
  readonly remembered: boolean
  readonly expiresAt: number
  // Time left until expiresAt, on the store's clock.
  readonly remainingMs: number
}

interface RecordEntry {
  readonly session: GatewaySession
  readonly remembered: boolean
  readonly createdAt: number
  lastActiveAt: number
  readonly credentialFingerprint: string
}

function digest(token: string): string {
  return createHash('sha256').update(token).digest('hex')
}

function validLimits(value: unknown): value is SessionLimits {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  const { idleMs, absoluteMs } = value as Record<string, unknown>
  return (
    typeof idleMs === 'number' &&
    typeof absoluteMs === 'number' &&
    Number.isSafeInteger(idleMs) &&
    Number.isSafeInteger(absoluteMs) &&
    idleMs > 0 &&
    absoluteMs > 0 &&
    idleMs <= absoluteMs
  )
}

// Validates an operator-supplied policy; a missing kind takes its default.
export function sessionPolicyFrom(value: unknown): SessionPolicy {
  if (value === undefined) return DEFAULT_SESSION_POLICY
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error('invalid gateway session policy')
  }
  const { standard, remembered, ...rest } = value as Record<string, unknown>
  if (Object.keys(rest).length !== 0) throw new Error('invalid gateway session policy')
  const chosen = {
    standard: standard ?? DEFAULT_SESSION_POLICY.standard,
    remembered: remembered ?? DEFAULT_SESSION_POLICY.remembered,
  }
  if (!validLimits(chosen.standard) || !validLimits(chosen.remembered)) {
    throw new Error('invalid gateway session policy')
  }
  return {
    standard: { idleMs: chosen.standard.idleMs, absoluteMs: chosen.standard.absoluteMs },
    remembered: { idleMs: chosen.remembered.idleMs, absoluteMs: chosen.remembered.absoluteMs },
  }
}

// Reject duplicate, malformed and ambiguous cookies rather than selecting an
// arbitrary value. Browser cookies are untrusted input.
export function sessionTokenFromCookie(header: string | undefined): string | null {
  if (header === undefined || header.length > 4096) return null
  let token: string | null = null
  for (const entry of header.split(';')) {
    const part = entry.trim()
    const equals = part.indexOf('=')
    if (equals < 0) continue
    if (part.slice(0, equals) !== SESSION_COOKIE) continue
    if (token !== null) return null
    const candidate = part.slice(equals + 1)
    if (!/^[A-Za-z0-9_-]{43}$/.test(candidate)) return null
    token = candidate
  }
  return token
}

// SameSite=Lax, not Strict: Chrome on iPad (WebKit) leaves a Strict cookie off
// the first load of a new tab, even for a typed address, so each new tab asked
// for the password. Lax still keeps the cookie off cross-site subrequests; every
// request that changes state is a POST or a WebSocket that checks Origin.
// maxAgeSeconds: the time left until the login expires, so that the browser
// keeps the cookie after the app is closed exactly as long as the server
// accepts it.
export function sessionCookie(token: string, maxAgeSeconds?: number): string {
  if (!/^[A-Za-z0-9_-]{43}$/.test(token)) throw new Error('invalid session token')
  const maxAge =
    maxAgeSeconds === undefined ? '' : `; Max-Age=${Math.max(0, Math.floor(maxAgeSeconds))}`
  return `${SESSION_COOKIE}=${token}; Path=/; HttpOnly; Secure; SameSite=Lax${maxAge}`
}

export function clearSessionCookie(): string {
  return `${SESSION_COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0`
}

function validStored(value: unknown): value is StoredSession {
  if (!value || typeof value !== 'object') return false
  const s = value as Record<string, unknown>
  return (
    typeof s.tokenDigest === 'string' &&
    /^[0-9a-f]{64}$/.test(s.tokenDigest) &&
    typeof s.userId === 'string' &&
    s.userId.length > 0 &&
    typeof s.sessionId === 'string' &&
    /^[0-9a-f]{32}$/.test(s.sessionId) &&
    typeof s.remembered === 'boolean' &&
    typeof s.createdAt === 'number' &&
    Number.isSafeInteger(s.createdAt) &&
    typeof s.lastActiveAt === 'number' &&
    Number.isSafeInteger(s.lastActiveAt) &&
    typeof s.credentialFingerprint === 'string'
  )
}

export function createGatewaySessions(options: SessionStoreOptions = {}) {
  const now = options.now ?? Date.now
  const policy = sessionPolicyFrom(options.policy)
  const maxSessions = options.maxSessions ?? 32
  const maxSessionsPerUser = options.maxSessionsPerUser ?? 8
  const fingerprint = options.credentialFingerprint ?? (() => '')
  if (
    !Number.isSafeInteger(maxSessions) ||
    maxSessions <= 0 ||
    !Number.isSafeInteger(maxSessionsPerUser) ||
    maxSessionsPerUser <= 0
  ) {
    throw new Error('invalid gateway session limits')
  }
  // Keyed by token digest; insertion order is sign-in order.
  const sessions = new Map<string, RecordEntry>()

  const limitsOf = (entry: RecordEntry) => (entry.remembered ? policy.remembered : policy.standard)
  const expiresAt = (entry: RecordEntry) =>
    Math.min(
      entry.lastActiveAt + limitsOf(entry).idleMs,
      entry.createdAt + limitsOf(entry).absoluteMs,
    )

  function persist(): void {
    if (!options.persistence) return
    options.persistence.save(
      [...sessions.entries()].map(([tokenDigest, entry]) => ({
        tokenDigest,
        userId: entry.session.userId,
        sessionId: entry.session.sessionId,
        remembered: entry.remembered,
        createdAt: entry.createdAt,
        lastActiveAt: entry.lastActiveAt,
        credentialFingerprint: entry.credentialFingerprint,
      })),
    )
  }

  function purgeExpired(): boolean {
    const time = now()
    let changed = false
    for (const [key, entry] of sessions) {
      if (expiresAt(entry) <= time) {
        sessions.delete(key)
        changed = true
      }
    }
    return changed
  }

  function resolve(token: string): RecordEntry | null {
    const key = digest(token)
    const entry = sessions.get(key)
    if (!entry) return null
    if (expiresAt(entry) <= now()) {
      sessions.delete(key)
      persist()
      return null
    }
    return entry
  }

  // Restore persisted logins, dropping malformed and expired ones and those
  // of removed accounts or changed passwords.
  if (options.persistence) {
    const loaded = options.persistence.load()
    const time = now()
    for (const stored of loaded) {
      if (!validStored(stored)) continue
      if (fingerprint(stored.userId) !== stored.credentialFingerprint) continue
      if (stored.createdAt > time || stored.lastActiveAt > time) continue
      const entry: RecordEntry = {
        session: { userId: stored.userId, sessionId: stored.sessionId },
        remembered: stored.remembered,
        createdAt: stored.createdAt,
        lastActiveAt: stored.lastActiveAt,
        credentialFingerprint: stored.credentialFingerprint,
      }
      if (expiresAt(entry) <= time) continue
      sessions.set(stored.tokenDigest, entry)
    }
    while (sessions.size > maxSessions) {
      const oldest = sessions.keys().next().value
      if (oldest === undefined) break
      sessions.delete(oldest)
    }
    if (sessions.size !== loaded.length) persist()
  }

  return {
    issue(userId: string, remembered = false): IssuedSession {
      if (!userId.trim()) throw new Error('user ID required')
      purgeExpired()
      // Drop the oldest session belonging to this user once at the per-user
      // limit. Invalidation is visible to the WebSocket recheck callback.
      const owned = [...sessions.entries()].filter(([, entry]) => entry.session.userId === userId)
      if (owned.length >= maxSessionsPerUser) {
        const oldest = owned[0]
        if (oldest) sessions.delete(oldest[0])
      }
      // Preserve space for other users: never evict their sessions.
      if (sessions.size >= maxSessions) {
        const oldestOwn = [...sessions.entries()].find(
          ([, entry]) => entry.session.userId === userId,
        )
        if (!oldestOwn) throw new Error('gateway session limit reached')
        sessions.delete(oldestOwn[0])
      }
      const token = randomBytes(32).toString('base64url')
      const session = { userId, sessionId: randomBytes(16).toString('hex') }
      const time = now()
      const entry: RecordEntry = {
        session,
        remembered,
        createdAt: time,
        lastActiveAt: time,
        credentialFingerprint: fingerprint(userId) ?? '',
      }
      sessions.set(digest(token), entry)
      persist()
      return {
        token,
        session,
        remembered,
        expiresAt: expiresAt(entry),
        remainingMs: expiresAt(entry) - time,
      }
    },
    // Records real use: extends the idle limit, never past the total limit.
    touch(token: string): IssuedSession | null {
      const entry = resolve(token)
      if (!entry) return null
      entry.lastActiveAt = now()
      persist()
      return {
        token,
        session: entry.session,
        remembered: entry.remembered,
        expiresAt: expiresAt(entry),
        remainingMs: expiresAt(entry) - entry.lastActiveAt,
      }
    },
    authenticate(request: IncomingMessage): Promise<GatewaySession | null> {
      const header = request.headers.cookie
      const token = sessionTokenFromCookie(header)
      return Promise.resolve(token === null ? null : (resolve(token)?.session ?? null))
    },
    sessionValid(session: GatewaySession): Promise<boolean> {
      if (purgeExpired()) persist()
      for (const entry of sessions.values()) {
        if (
          entry.session.sessionId === session.sessionId &&
          entry.session.userId === session.userId
        )
          return Promise.resolve(true)
      }
      return Promise.resolve(false)
    },
    revoke(token: string): void {
      if (sessions.delete(digest(token))) persist()
    },
    revokeUser(userId: string): void {
      let changed = false
      for (const [key, entry] of sessions) {
        if (entry.session.userId === userId) {
          sessions.delete(key)
          changed = true
        }
      }
      if (changed) persist()
    },
  }
}
