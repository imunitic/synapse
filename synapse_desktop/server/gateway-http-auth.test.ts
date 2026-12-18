import { createServer, request as httpRequest, type Server } from 'node:http'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { attachGatewayHttpAuth } from './gateway-http-auth.ts'
import { createGatewaySessions, sessionCookie } from './gateway-sessions.ts'
import { VERIFIER_BUSY } from './gateway-password-verifier.ts'
import { MAX_AGGREGATE_ATTEMPTS } from './gateway-login-limiter.ts'
import { within } from './gateway-test-waits.ts'

// The sign-in body deadline of the stalled-request test, and so the wait for its cut.
const BODY_TIMEOUT_MS = 75

const ORIGIN = 'https://synapse.example.test'
const openServers: Server[] = []

async function fixture(maxAttempts = 5, onLogout?: () => void) {
  const server = createServer()
  openServers.push(server)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (address === null || typeof address === 'string') throw new Error('invalid listen address')
  const host = `127.0.0.1:${address.port}`
  const sessions = createGatewaySessions()
  let checks = 0
  attachGatewayHttpAuth(server, {
    publicHost: host,
    publicOrigin: ORIGIN,
    sessions,
    maxAttempts,
    onLogout,
    verifyCredentials: async (username, password) => {
      checks += 1
      return username === 'alice' && password === 'fixture-password' ? 'alice' : null
    },
  })
  return {
    host,
    sessions,
    checks: () => checks,
    request: (
      path: string,
      method = 'GET',
      body?: string,
      cookie?: string,
      origin: string | null = ORIGIN,
    ) =>
      fetch(`http://${host}${path}`, {
        method,
        headers: {
          ...(origin === null ? {} : { Origin: origin }),
          ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
          ...(cookie === undefined ? {} : { Cookie: cookie }),
        },
        body,
      }),
  }
}

afterEach(async () => {
  await Promise.all(
    openServers.splice(0).map(
      (server) =>
        new Promise<void>((resolve) => {
          server.closeAllConnections()
          server.close(() => resolve())
        }),
    ),
  )
})

describe('private gateway HTTP authentication', () => {
  it('issues an opaque, secure cookie only after trusted verification', async () => {
    const f = await fixture()
    const invalid = await f.request(
      '/auth/session',
      'POST',
      JSON.stringify({ username: 'alice', password: 'bad' }),
    )
    expect(invalid.status).toBe(401)
    expect(invalid.headers.get('set-cookie')).toBeNull()

    const good = await f.request(
      '/auth/session',
      'POST',
      JSON.stringify({ username: 'alice', password: 'fixture-password' }),
    )
    expect(good.status).toBe(200)
    const cookie = good.headers.get('set-cookie') ?? ''
    expect(cookie).toContain('HttpOnly; Secure; SameSite=Strict')
    const tokenCookie = cookie.split(';')[0]
    expect(tokenCookie).toMatch(/^synapse_session=[A-Za-z0-9_-]{43}$/)
    expect(cookie).not.toContain('fixture-password')
    expect((await f.request('/auth/me', 'GET', undefined, tokenCookie)).status).toBe(200)
    expect(f.checks()).toBe(2)
  })

  it('revokes on logout, clears cookie and denies session reuse', async () => {
    const f = await fixture()
    const login = await f.request(
      '/auth/session',
      'POST',
      JSON.stringify({ username: 'alice', password: 'fixture-password' }),
    )
    const cookie = (login.headers.get('set-cookie') ?? '').split(';')[0]
    expect((await f.request('/auth/me', 'GET', undefined, cookie)).status).toBe(200)
    const logout = await f.request('/auth/logout', 'POST', undefined, cookie)
    expect(logout.status).toBe(200)
    expect(logout.headers.get('set-cookie')).toContain('Max-Age=0')
    expect((await f.request('/auth/me', 'GET', undefined, cookie)).status).toBe(401)
  })

  it('clears the cookie after revocation even when connection cleanup throws', async () => {
    const warning = vi.spyOn(console, 'error').mockImplementation(() => {})
    try {
      const cleanup = vi.fn(() => {
        throw new Error('fixture-secret')
      })
      const f = await fixture(5, cleanup)
      const issued = f.sessions.issue('alice')
      const cookie = `synapse_session=${issued.token}`
      const logout = await f.request('/auth/logout', 'POST', undefined, cookie)
      expect(logout.status).toBe(200)
      expect(logout.headers.get('set-cookie')).toContain('Max-Age=0')
      expect(cleanup).toHaveBeenCalledOnce()
      expect(warning).toHaveBeenCalledWith('Synapse gateway: logout connection cleanup failed')
      expect((await f.request('/auth/me', 'GET', undefined, cookie)).status).toBe(401)
    } finally {
      warning.mockRestore()
    }
  })

  it('refuses cross-origin requests and disallowed methods', async () => {
    const f = await fixture()
    const credentials = JSON.stringify({ username: 'alice', password: 'fixture-password' })
    expect(
      (await f.request('/auth/session', 'POST', credentials, undefined, 'https://attacker.example'))
        .status,
    ).toBe(403)
    expect(
      (await f.request('/auth/logout', 'POST', undefined, undefined, 'https://attacker.example'))
        .status,
    ).toBe(403)
    // Each refusal says what the route takes.
    for (const [path, method, allow] of [
      ['/auth/session', 'GET', 'POST'],
      ['/auth/logout', 'GET', 'POST'],
      ['/auth/activity', 'GET', 'POST'],
      ['/auth/me', 'POST', 'GET'],
    ] as const) {
      const refused = await f.request(path, method)
      expect(refused.status, `${method} ${path}`).toBe(405)
      expect(refused.headers.get('Allow'), `${method} ${path}`).toBe(allow)
    }
    expect(f.checks()).toBe(0)
  })

  it('accepts same-origin browser GET without Origin but rejects a foreign Origin', async () => {
    const f = await fixture()
    const issued = f.sessions.issue('alice')
    const cookie = `synapse_session=${issued.token}`
    expect((await f.request('/auth/me', 'GET', undefined, cookie, null)).status).toBe(200)
    expect(
      (await f.request('/auth/me', 'GET', undefined, cookie, 'https://attacker.example')).status,
    ).toBe(403)
  })

  it('reports password verifier saturation as busy rather than bad credentials', async () => {
    const server = createServer()
    openServers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid address')
    const host = `127.0.0.1:${address.port}`
    attachGatewayHttpAuth(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions: createGatewaySessions(),
      verifyCredentials: async () => VERIFIER_BUSY,
    })
    const response = await fetch(`http://${host}/auth/session`, {
      method: 'POST',
      headers: { Origin: ORIGIN, 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({ username: 'alice', password: 'some-password' }),
    })
    expect(response.status).toBe(503)
    expect(await response.json()).toEqual({ error: 'service_busy' })
  })

  it('reports a missing trusted client identity as a server fault, not rate limiting', async () => {
    const server = createServer()
    openServers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid address')
    const host = `127.0.0.1:${address.port}`
    let verified = false
    attachGatewayHttpAuth(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions: createGatewaySessions(),
      peerKey: () => null,
      verifyCredentials: async () => {
        verified = true
        return 'alice'
      },
    })
    const errorLog = vi.spyOn(console, 'error').mockImplementation(() => {})
    try {
      for (let attempt = 0; attempt < 2; attempt += 1) {
        const response = await fetch(`http://${host}/auth/session`, {
          method: 'POST',
          headers: { Origin: ORIGIN, 'Content-Type': 'application/json' },
          body: JSON.stringify({ username: 'alice', password: 'some-password' }),
        })
        expect(response.status).toBe(503)
        expect(await response.json()).toEqual({ error: 'service_unavailable' })
      }
      expect(errorLog).toHaveBeenCalledTimes(1)
      expect(verified).toBe(false)
    } finally {
      errorLog.mockRestore()
    }
  })

  it('cuts off a stalled login body before credential verification', async () => {
    const server = createServer()
    openServers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid address')
    let verifications = 0
    attachGatewayHttpAuth(server, {
      publicHost: `127.0.0.1:${address.port}`,
      publicOrigin: ORIGIN,
      sessions: createGatewaySessions(),
      loginBodyTimeoutMs: BODY_TIMEOUT_MS,
      verifyCredentials: async () => {
        verifications += 1
        return 'alice'
      },
    })
    await new Promise<void>((resolve, reject) => {
      const watchdog = setTimeout(
        () => reject(new Error('stalled request was not cut off')),
        within(BODY_TIMEOUT_MS),
      )
      const req = httpRequest({
        hostname: '127.0.0.1',
        port: address.port,
        path: '/auth/session',
        method: 'POST',
        headers: {
          Origin: ORIGIN,
          'Content-Type': 'application/json',
          'Transfer-Encoding': 'chunked',
        },
      })
      req.on('error', () => {
        clearTimeout(watchdog)
        resolve()
      })
      req.on('response', () => {
        clearTimeout(watchdog)
        reject(new Error('stalled request unexpectedly received a successful response'))
      })
      req.write('{"username":"alice",')
    })
    expect(verifications).toBe(0)
  })

  it('limits login attempts and never invokes verifier once rate limited', async () => {
    const f = await fixture(2)
    const body = JSON.stringify({ username: 'alice', password: 'wrong' })
    expect((await f.request('/auth/session', 'POST', body)).status).toBe(401)
    expect((await f.request('/auth/session', 'POST', body)).status).toBe(401)
    const refused = await f.request('/auth/session', 'POST', body)
    expect(refused.status).toBe(429)
    // The wait is the rest of the peer's minute, in whole seconds, in the header and the body.
    const seconds = Number(refused.headers.get('Retry-After'))
    expect(Number.isInteger(seconds) && seconds >= 1 && seconds <= 60).toBe(true)
    expect(await refused.json()).toEqual({ error: 'too_many_attempts', retryAfterSeconds: seconds })
    expect(refused.headers.get('Cache-Control')).toBe('no-store')
    expect(f.checks()).toBe(2)
  })

  it('rejects malformed payloads and an unauthenticated status check', async () => {
    const f = await fixture()
    expect((await f.request('/auth/me')).status).toBe(401)
    expect((await f.request('/auth/session', 'POST', '{}')).status).toBe(400)
    expect((await f.request('/auth/session', 'POST', 'not-json')).status).toBe(400)
    expect(f.checks()).toBe(0)
  })
})

describe('private gateway login lifetime', () => {
  const login = (f: Awaited<ReturnType<typeof fixture>>, extra: object = {}) =>
    f.request(
      '/auth/session',
      'POST',
      JSON.stringify({ username: 'alice', password: 'fixture-password', ...extra }),
    )
  const cookieOf = (response: Response) => (response.headers.get('set-cookie') ?? '').split(';')[0]
  const maxAgeOf = (response: Response) =>
    Number(/Max-Age=(\d+)/.exec(response.headers.get('set-cookie') ?? '')?.[1])

  it('gives standard and remembered logins a cookie Max-Age matching their idle limit', async () => {
    const f = await fixture(20)
    const standard = await login(f)
    expect(standard.status).toBe(200)
    expect(standard.headers.get('set-cookie')).toContain('HttpOnly; Secure; SameSite=Strict')
    expect(maxAgeOf(standard)).toBe(24 * 60 * 60)
    const remembered = await login(f, { remember: true })
    expect(maxAgeOf(remembered)).toBe(30 * 24 * 60 * 60)
    expect((await login(f, { remember: false })).status).toBe(200)
    for (const remember of ['yes', 1, null, {}]) {
      expect((await login(f, { remember })).status).toBe(400)
    }
  })

  it('extends a login on reported activity and renews its cookie', async () => {
    const f = await fixture()
    const cookie = cookieOf(await login(f))
    const activity = await f.request('/auth/activity', 'POST', undefined, cookie)
    expect(activity.status).toBe(200)
    expect(cookieOf(activity)).toBe(cookie)
    expect(maxAgeOf(activity)).toBeGreaterThan(24 * 60 * 60 - 5)
    expect((await f.request('/auth/activity', 'GET', undefined, cookie)).status).toBe(405)
    expect((await f.request('/auth/activity', 'POST')).status).toBe(401)
  })

  it('refuses activity from a foreign Origin and never revives an ended login', async () => {
    const f = await fixture()
    const cookie = cookieOf(await login(f))
    expect(
      (await f.request('/auth/activity', 'POST', undefined, cookie, 'https://evil.example')).status,
    ).toBe(403)
    expect((await f.request('/auth/activity', 'POST', undefined, cookie, null)).status).toBe(403)
    expect((await f.request('/auth/logout', 'POST', undefined, cookie)).status).toBe(200)
    const after = await f.request('/auth/activity', 'POST', undefined, cookie)
    expect(after.status).toBe(401)
    expect(after.headers.get('set-cookie')).toBeNull()
  })

  it('returns the user ID from /auth/me when signed in, and nothing else otherwise', async () => {
    const f = await fixture()
    const cookie = cookieOf(await login(f))
    const me = await f.request('/auth/me', 'GET', undefined, cookie)
    expect(await me.json()).toEqual({ authenticated: true, userId: 'alice' })
    const anonymous = await f.request('/auth/me')
    expect(anonymous.status).toBe(401)
    expect(await anonymous.json()).toEqual({ authenticated: false })
  })
})

describe('sign-in bodies the gateway does not take', () => {
  // A POST to /auth/session sent by hand: `chunks` are written one by one, with no declared length
  // unless `length` is given. Resolves with the status and the body, or the error.
  function post(
    host: string,
    chunks: string[],
    headers: Record<string, string>,
  ): Promise<{ status: number; body: string; connection?: string } | { error: string }> {
    const [hostname, port] = host.split(':')
    return new Promise((resolve) => {
      const request = httpRequest(
        {
          hostname,
          port: Number(port),
          path: '/auth/session',
          method: 'POST',
          headers: { Origin: ORIGIN, ...headers },
        },
        (response) => {
          let body = ''
          response.on('data', (chunk: Buffer) => (body += chunk.toString()))
          response.on('end', () =>
            resolve({
              status: response.statusCode ?? 0,
              body,
              ...(response.headers.connection === undefined
                ? {}
                : { connection: response.headers.connection }),
            }),
          )
        },
      )
      request.on('error', (error) => resolve({ error: error.message }))
      for (const chunk of chunks) request.write(chunk)
      request.end()
    })
  }

  it('answers 415 to a body that is not JSON, without checking it', async () => {
    const f = await fixture()
    const answer = await post(f.host, ['username=alice&password=x'], {
      'Content-Type': 'application/x-www-form-urlencoded',
    })
    expect(answer).toEqual({
      status: 415,
      body: JSON.stringify({ error: 'unsupported_media_type' }),
      connection: 'close',
    })
    expect(f.checks()).toBe(0)
  })

  it('answers 413 to a declared length over the limit before reading it', async () => {
    const f = await fixture()
    const body = JSON.stringify({ username: 'alice', password: 'x'.repeat(5000) })
    const answer = await post(f.host, [body], {
      'Content-Type': 'application/json',
      'Content-Length': String(Buffer.byteLength(body)),
    })
    expect(answer).toMatchObject({
      status: 413,
      body: JSON.stringify({ error: 'payload_too_large' }),
      connection: 'close',
    })
    expect(f.checks()).toBe(0)
  })

  it('answers 413 to a streamed body once it passes the limit', async () => {
    const f = await fixture()
    const answer = await post(f.host, ['{"username":"alice","password":"', 'x'.repeat(5000)], {
      'Content-Type': 'application/json',
    })
    // The answer may race the rest of the upload; either way nothing is checked.
    if ('status' in answer) {
      expect(answer).toMatchObject({
        status: 413,
        body: JSON.stringify({ error: 'payload_too_large' }),
      })
    }
    expect(f.checks()).toBe(0)
  })

  it('still answers 400 to JSON that is not credentials', async () => {
    const f = await fixture()
    const answer = await post(f.host, ['{"username":"alice"}'], {
      'Content-Type': 'application/json',
    })
    expect(answer).toMatchObject({
      status: 400,
      body: JSON.stringify({ error: 'invalid_request' }),
    })
  })
})

describe('sign-in attempts from many addresses (accepted risk, pwa-013 M3)', () => {
  it('refuses a real sign-in once rotated addresses use up the aggregate bound, and logs it once', async () => {
    const server = createServer()
    openServers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid address')
    const host = `127.0.0.1:${address.port}`
    const checked: string[] = []
    attachGatewayHttpAuth(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions: createGatewaySessions(),
      // Test-only: each attempt names its address, as a trusted proxy would report it.
      peerKey: (request) => String(request.headers['x-test-peer']),
      verifyCredentials: async (username, password) => {
        checked.push(password)
        return username === 'alice' && password === 'right' ? 'alice' : null
      },
    })
    const errors = vi.spyOn(console, 'error').mockImplementation(() => {})
    const attempt = (peer: string, password: string) =>
      fetch(`http://${host}/auth/session`, {
        method: 'POST',
        headers: { Origin: ORIGIN, 'Content-Type': 'application/json', 'X-Test-Peer': peer },
        body: JSON.stringify({ username: 'alice', password }),
      })
    try {
      // One guess from each of 30 addresses: each is under its own limit of 5.
      for (let i = 0; i < MAX_AGGREGATE_ATTEMPTS; i++) {
        expect((await attempt(`198.51.100.${i}`, 'guess')).status).toBe(401)
      }
      expect(errors).not.toHaveBeenCalled()
      // The real user, from an address never seen, with the right password: refused, and the
      // password is not even checked.
      const refused = await attempt('203.0.113.7', 'right')
      expect(refused.status).toBe(429)
      expect(Number(refused.headers.get('Retry-After'))).toBeGreaterThan(0)
      expect(checked).not.toContain('right')
      expect(errors).toHaveBeenCalledTimes(1)
      const message = String(errors.mock.calls[0]?.[0])
      expect(message).toContain(`reached ${MAX_AGGREGATE_ATTEMPTS}`)
      expect(message).toContain(`${MAX_AGGREGATE_ATTEMPTS} addresses`)
      // No address, name or password in the log.
      expect(message).not.toMatch(/198\.51|203\.0|alice|right|guess/)
      // Logged at most once a minute.
      expect((await attempt('203.0.113.8', 'right')).status).toBe(429)
      expect(errors).toHaveBeenCalledTimes(1)
    } finally {
      errors.mockRestore()
    }
  })

  it('does not log a refusal by the limit of a single address', async () => {
    const f = await fixture(2)
    const errors = vi.spyOn(console, 'error').mockImplementation(() => {})
    try {
      const credentials = JSON.stringify({ username: 'alice', password: 'wrong' })
      for (let i = 0; i < 2; i++) await f.request('/auth/session', 'POST', credentials)
      expect((await f.request('/auth/session', 'POST', credentials)).status).toBe(429)
      expect(errors).not.toHaveBeenCalled()
    } finally {
      errors.mockRestore()
    }
  })
})

describe('a fault behind the auth endpoints', () => {
  // A server whose password check or session store fails as given.
  async function failing(fault: { verify?: boolean; issue?: boolean; authenticate?: boolean }) {
    const server = createServer()
    openServers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (address === null || typeof address === 'string') throw new Error('invalid listen address')
    const host = `127.0.0.1:${address.port}`
    const real = createGatewaySessions()
    const sessions: typeof real = {
      ...real,
      issue: (...args) => {
        if (fault.issue) throw new Error('fixture store failure')
        return real.issue(...args)
      },
      authenticate: async (...args) => {
        if (fault.authenticate) throw new Error('fixture store failure')
        return real.authenticate(...args)
      },
    }
    attachGatewayHttpAuth(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions,
      verifyCredentials: async () => {
        if (fault.verify) throw new Error('fixture verifier failure')
        return 'alice'
      },
    })
    const login = () =>
      fetch(`http://${host}/auth/session`, {
        method: 'POST',
        headers: { Origin: ORIGIN, 'Content-Type': 'application/json' },
        body: JSON.stringify({ username: 'alice', password: 'fixture-password' }),
      })
    return { host, login, issued: real.issue('alice') }
  }

  it('answers a sign-in 503 with no cookie, not a wrong password', async () => {
    for (const fault of [{ verify: true }, { issue: true }]) {
      const response = await (await failing(fault)).login()
      expect(response.status).toBe(503)
      expect(await response.json()).toEqual({ error: 'service_unavailable' })
      expect(response.headers.get('set-cookie')).toBeNull()
    }
  })

  it('answers /auth/me 503 when the session store fails', async () => {
    const f = await failing({ authenticate: true })
    const cookie = sessionCookie(f.issued.token).split(';')[0] ?? ''
    const response = await fetch(`http://${f.host}/auth/me`, {
      headers: { Origin: ORIGIN, Cookie: cookie },
    })
    expect(response.status).toBe(503)
  })
})
