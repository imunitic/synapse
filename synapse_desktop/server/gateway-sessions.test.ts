import type { IncomingMessage } from 'node:http'
import { describe, expect, it } from 'vitest'
import {
  clearSessionCookie,
  createGatewaySessions,
  sessionCookie,
  sessionTokenFromCookie,
  DEFAULT_SESSION_POLICY,
  SESSION_COOKIE,
  sessionPolicyFrom,
  type SessionPolicy,
  type StoredSession,
} from './gateway-sessions.ts'

const fixed = (ms: number): SessionPolicy => ({
  standard: { idleMs: ms, absoluteMs: ms },
  remembered: { idleMs: ms, absoluteMs: ms },
})
const POLICY: SessionPolicy = {
  standard: { idleMs: 100, absoluteMs: 1000 },
  remembered: { idleMs: 500, absoluteMs: 3000 },
}

function request(cookie?: string): IncomingMessage {
  return { headers: cookie === undefined ? {} : { cookie } } as IncomingMessage
}

describe('private gateway sessions', () => {
  it('issues opaque tokens and authenticates only the session owner', async () => {
    const store = createGatewaySessions()
    const issued = store.issue('alice')
    expect(issued.token).toMatch(/^[A-Za-z0-9_-]{43}$/)
    expect(issued.token).not.toContain('alice')
    expect(await store.authenticate(request(`${SESSION_COOKIE}=${issued.token}`))).toEqual(
      issued.session,
    )
    expect(await store.sessionValid(issued.session)).toBe(true)
    expect(await store.authenticate(request())).toBeNull()
    expect(await store.authenticate(request(`${SESSION_COOKIE}=${'a'.repeat(43)}`))).toBeNull()
  })

  it('expires at the configured deadline and invalidates active WebSocket sessions', async () => {
    let time = 1000
    const store = createGatewaySessions({ now: () => time, policy: fixed(500) })
    const issued = store.issue('alice')
    time = 1499
    expect(await store.sessionValid(issued.session)).toBe(true)
    time = 1500
    expect(await store.authenticate(request(`${SESSION_COOKIE}=${issued.token}`))).toBeNull()
    expect(await store.sessionValid(issued.session)).toBe(false)
  })

  it('revokes a single session or all sessions belonging to a user', async () => {
    const store = createGatewaySessions()
    const first = store.issue('alice')
    const second = store.issue('alice')
    const other = store.issue('bob')
    store.revoke(first.token)
    expect(await store.sessionValid(first.session)).toBe(false)
    expect(await store.sessionValid(second.session)).toBe(true)
    store.revokeUser('alice')
    expect(await store.sessionValid(second.session)).toBe(false)
    expect(await store.sessionValid(other.session)).toBe(true)
  })

  it('refuses ambiguous cookies and invalid token formats', () => {
    const token = 'a'.repeat(43)
    expect(sessionTokenFromCookie(`${SESSION_COOKIE}=${token}`)).toBe(token)
    expect(sessionTokenFromCookie(`foo=1; ${SESSION_COOKIE}=${token}`)).toBe(token)
    expect(
      sessionTokenFromCookie(`${SESSION_COOKIE}=${token}; ${SESSION_COOKIE}=${token}`),
    ).toBeNull()
    expect(sessionTokenFromCookie(`${SESSION_COOKIE}=${token}%0a`)).toBeNull()
    expect(sessionTokenFromCookie(`${SESSION_COOKIE}=${token}; ${'x'.repeat(4096)}`)).toBeNull()
    expect(sessionTokenFromCookie(undefined)).toBeNull()
  })

  it('sets restrictive cookies and clears them with matching attributes', () => {
    const token = 'b'.repeat(43)
    expect(sessionCookie(token)).toContain('HttpOnly; Secure; SameSite=Strict')
    expect(sessionCookie(token)).toContain('Path=/')
    expect(clearSessionCookie()).toContain('Max-Age=0')
    expect(clearSessionCookie()).toContain('Path=/; HttpOnly; Secure; SameSite=Strict')
    expect(() => sessionCookie('bad')).toThrow()
  })

  it('bounds active sessions, then admits new sessions after expiration', () => {
    let time = 0
    const store = createGatewaySessions({ now: () => time, policy: fixed(100), maxSessions: 1 })
    store.issue('alice')
    expect(() => store.issue('bob')).toThrow(/limit reached/)
    time = 100
    expect(() => store.issue('bob')).not.toThrow()
  })

  it('evicts the oldest session for the same user and invalidates its open-socket identity', async () => {
    const store = createGatewaySessions({ maxSessions: 3, maxSessionsPerUser: 2 })
    const first = store.issue('alice')
    const second = store.issue('alice')
    const bob = store.issue('bob')
    const third = store.issue('alice')
    expect(await store.sessionValid(first.session)).toBe(false)
    expect(await store.authenticate(request(`${SESSION_COOKIE}=${first.token}`))).toBeNull()
    expect(await store.sessionValid(second.session)).toBe(true)
    expect(await store.sessionValid(third.session)).toBe(true)
    expect(await store.sessionValid(bob.session)).toBe(true)
  })

  it('rejects missing user identity and invalid store limits', () => {
    const store = createGatewaySessions()
    expect(() => store.issue('')).toThrow()
    expect(() => createGatewaySessions({ policy: fixed(0) })).toThrow()
    expect(() => createGatewaySessions({ maxSessions: 0 })).toThrow()
  })
})

describe('gateway session policy', () => {
  it('applies the defaults and refuses invalid durations', () => {
    expect(sessionPolicyFrom(undefined)).toEqual(DEFAULT_SESSION_POLICY)
    expect(DEFAULT_SESSION_POLICY.standard).toEqual({
      idleMs: 86_400_000,
      absoluteMs: 2_592_000_000,
    })
    expect(DEFAULT_SESSION_POLICY.remembered).toEqual({
      idleMs: 2_592_000_000,
      absoluteMs: 7_776_000_000,
    })
    expect(sessionPolicyFrom({ standard: { idleMs: 1, absoluteMs: 2 } }).remembered).toEqual(
      DEFAULT_SESSION_POLICY.remembered,
    )
    for (const bad of [
      null,
      [],
      { standard: { idleMs: 0, absoluteMs: 10 } },
      { standard: { idleMs: -1, absoluteMs: 10 } },
      { standard: { idleMs: 1.5, absoluteMs: 10 } },
      { standard: { idleMs: 20, absoluteMs: 10 } },
      { standard: { idleMs: '1', absoluteMs: 10 } },
      { remembered: { idleMs: 1 } },
      { other: {} },
    ]) {
      expect(() => sessionPolicyFrom(bad)).toThrow('invalid gateway session policy')
    }
  })

  it('ends a login after the idle limit, and only touch extends it', async () => {
    let time = 0
    const store = createGatewaySessions({ now: () => time, policy: POLICY })
    const issued = store.issue('alice')
    expect(issued.expiresAt).toBe(100)
    expect(issued.remainingMs).toBe(100)
    time = 90
    // Neither authenticating nor checking an open socket counts as activity.
    expect(await store.authenticate(request(`${SESSION_COOKIE}=${issued.token}`))).not.toBeNull()
    expect(await store.sessionValid(issued.session)).toBe(true)
    time = 100
    expect(await store.sessionValid(issued.session)).toBe(false)
    expect(store.touch(issued.token)).toBeNull()
  })

  it('never extends a login past the total limit, whatever the activity', async () => {
    let time = 0
    const store = createGatewaySessions({ now: () => time, policy: POLICY })
    const issued = store.issue('alice')
    for (time = 50; time < 1000; time += 50) {
      const touched = store.touch(issued.token)
      expect(touched).not.toBeNull()
      expect(touched?.expiresAt).toBe(Math.min(time + 100, 1000))
    }
    time = 1000
    expect(store.touch(issued.token)).toBeNull()
    expect(await store.sessionValid(issued.session)).toBe(false)
  })

  it('gives a remembered login its own limits', () => {
    let time = 0
    const store = createGatewaySessions({ now: () => time, policy: POLICY })
    const remembered = store.issue('alice', true)
    expect(remembered.remembered).toBe(true)
    expect(remembered.expiresAt).toBe(500)
    time = 400
    expect(store.touch(remembered.token)?.expiresAt).toBe(900)
  })

  it('cannot touch a revoked login', () => {
    const store = createGatewaySessions({ policy: POLICY })
    const issued = store.issue('alice')
    store.revoke(issued.token)
    expect(store.touch(issued.token)).toBeNull()
    expect(store.touch('a'.repeat(43))).toBeNull()
  })

  it('sets a Max-Age when given the time left', () => {
    const token = 'b'.repeat(43)
    expect(sessionCookie(token, 86_400)).toMatch(/; Max-Age=86400$/)
    expect(sessionCookie(token, -5)).toMatch(/; Max-Age=0$/)
    expect(sessionCookie(token)).not.toContain('Max-Age')
  })
})

describe('gateway session persistence', () => {
  function memory(initial: unknown[] = []) {
    const saved: { value: readonly StoredSession[] | null } = { value: null }
    return {
      saved,
      persistence: {
        load: () => initial,
        save: (sessions: readonly StoredSession[]) => {
          saved.value = sessions
        },
      },
    }
  }

  it('saves digests, never tokens, and restores logins after a restart', async () => {
    let time = 0
    const first = memory()
    const before = createGatewaySessions({
      now: () => time,
      policy: POLICY,
      persistence: first.persistence,
      credentialFingerprint: () => 'fp-alice',
    })
    const issued = before.issue('alice', true)
    const saved = first.saved.value ?? []
    expect(saved).toHaveLength(1)
    expect(JSON.stringify(saved)).not.toContain(issued.token)
    expect(saved[0]).toMatchObject({
      userId: 'alice',
      remembered: true,
      credentialFingerprint: 'fp-alice',
    })
    time = 300
    const after = createGatewaySessions({
      now: () => time,
      policy: POLICY,
      persistence: memory([...saved]).persistence,
      credentialFingerprint: () => 'fp-alice',
    })
    expect(await after.authenticate(request(`${SESSION_COOKIE}=${issued.token}`))).toEqual(
      issued.session,
    )
    expect(after.touch(issued.token)?.expiresAt).toBe(800)
  })

  it('drops expired, malformed, removed-account and changed-password logins at startup', async () => {
    let time = 0
    const first = memory()
    const store = createGatewaySessions({
      now: () => time,
      policy: POLICY,
      persistence: first.persistence,
      credentialFingerprint: (userId) => `fp-${userId}`,
    })
    const alice = store.issue('alice')
    const bob = store.issue('bob', true)
    const carol = store.issue('carol', true)
    const saved = [...(first.saved.value ?? []), { tokenDigest: 'nonsense' }, 'x']
    time = 200
    const second = memory(saved)
    const restarted = createGatewaySessions({
      now: () => time,
      policy: POLICY,
      persistence: second.persistence,
      // bob changed his password; carol's account is gone.
      credentialFingerprint: (userId) =>
        userId === 'bob' ? 'fp-new' : userId === 'carol' ? null : `fp-${userId}`,
    })
    for (const issued of [alice, bob, carol]) {
      expect(await restarted.authenticate(request(`${SESSION_COOKIE}=${issued.token}`))).toBeNull()
    }
    expect(second.saved.value).toEqual([])
  })

  it('removes a signed-out login from the saved logins at once', () => {
    const first = memory()
    const store = createGatewaySessions({ policy: POLICY, persistence: first.persistence })
    const issued = store.issue('alice')
    store.issue('bob')
    store.revoke(issued.token)
    expect(first.saved.value?.map((s) => s.userId)).toEqual(['bob'])
    store.revokeUser('bob')
    expect(first.saved.value).toEqual([])
  })
})
