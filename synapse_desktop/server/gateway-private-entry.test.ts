import { createServer, type Server } from 'node:http'
import { afterEach, describe, expect, it } from 'vitest'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { AUTH_PATHS } from './gateway-http-auth.ts'
import { hashGatewayPassword } from './gateway-password-verifier.ts'
import { createGatewaySessions } from './gateway-sessions.ts'

const ORIGIN = 'https://synapse.example.test'
const servers: Server[] = []

afterEach(async () => {
  await Promise.all(
    servers.splice(0).map(
      (server) =>
        new Promise<void>((resolve) => {
          server.closeAllConnections()
          server.close(() => resolve())
        }),
    ),
  )
})

describe('private PWA gateway HTTP composition', () => {
  it('has a single HTTP listener and routes login, protected assets and logout safely', async () => {
    const server = createServer()
    servers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid test address')
    const host = `127.0.0.1:${address.port}`
    const sessions = createGatewaySessions()
    attachPrivateGateway(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions,
      accounts: [
        {
          username: 'alice',
          userId: 'alice',
          passwordHash: await hashGatewayPassword('fixture-password-long'),
        },
      ],
      hosts: new Map(),
      assets: new Map([
        ['/', { content: '<html>private</html>', contentType: 'text/html' }],
        ['/assets/app.js', { content: 'console.log("private")', contentType: 'text/javascript' }],
      ]),
    })
    expect(server.listenerCount('request')).toBe(1)
    expect(server.listenerCount('upgrade')).toBe(1)
    const request = (path: string, options: RequestInit = {}) =>
      fetch(`http://${host}${path}`, options)
    const loginPage = await request('/login')
    expect(loginPage.status).toBe(200)
    const loginHtml = await loginPage.text()
    expect(loginHtml).toContain('id="login-form"')
    // "Remember me" is offered and off by default.
    expect(loginHtml).toContain('<input id="remember" name="remember" type="checkbox">')
    expect(loginPage.headers.get('content-security-policy')).toContain("default-src 'none'")
    const script = await request('/login.js')
    expect(script.status).toBe(200)
    const scriptText = await script.text()
    expect(scriptText).toContain("fetch('/auth/session'")
    expect(scriptText).toContain('JSON.stringify({ username, password, remember })')
    expect((await request('/login.css')).status).toBe(200)
    expect((await request('/login', { method: 'POST' })).status).toBe(405)
    expect((await request('/login?next=//other.example')).status).toBe(404)
    const navigation = await request('/', {
      headers: { Accept: 'text/html,application/xhtml+xml' },
      redirect: 'manual',
    })
    expect(navigation.status).toBe(302)
    expect(navigation.headers.get('location')).toBe('/login')
    expect((await request('/')).status).toBe(401)
    expect((await request('/assets/app.js', { headers: { Accept: 'text/html' } })).status).toBe(401)
    expect((await request('/auth/me', { headers: { Origin: ORIGIN } })).status).toBe(401)
    expect((await request('/api/bus')).status).toBe(401)
    expect(
      (
        await request('/auth/session', {
          method: 'POST',
          headers: { Origin: ORIGIN, 'Content-Type': 'application/json' },
          body: JSON.stringify({ username: 'alice', password: 'fixture-password-long' }),
        })
      ).status,
    ).toBe(200)
    const login = await request('/auth/session', {
      method: 'POST',
      headers: { Origin: ORIGIN, 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: 'alice', password: 'fixture-password-long' }),
    })
    expect(login.status).toBe(200)
    const cookie = (login.headers.get('set-cookie') ?? '').split(';')[0] ?? ''
    expect((await request('/', { headers: { Cookie: cookie } })).status).toBe(200)
    expect((await request('/assets/app.js', { headers: { Cookie: cookie } })).status).toBe(200)
    expect(
      (
        await request('/auth/me', {
          headers: { Origin: ORIGIN, Cookie: cookie },
        })
      ).status,
    ).toBe(200)
    expect(
      (
        await request('/auth/logout', {
          method: 'POST',
          headers: { Origin: ORIGIN, Cookie: cookie },
        })
      ).status,
    ).toBe(200)
    expect((await request('/', { headers: { Cookie: cookie } })).status).toBe(401)
    expect((await request('/auth/unknown', { headers: { Cookie: cookie } })).status).toBe(401)
  })

  it('sends every auth route, and only those, to the auth handler', async () => {
    const server = createServer()
    servers.push(server)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('invalid test address')
    const host = `127.0.0.1:${address.port}`
    attachPrivateGateway(server, {
      publicHost: host,
      publicOrigin: ORIGIN,
      sessions: createGatewaySessions(),
      accounts: [
        {
          username: 'alice',
          userId: 'alice',
          passwordHash: await hashGatewayPassword('fixture-password-long'),
        },
      ],
      hosts: new Map(),
      assets: new Map([['/', { content: '<html></html>', contentType: 'text/html' }]]),
    })
    // A method no auth route takes: the auth handler answers 405 in JSON with Allow, where the
    // frontend would answer a plain 405 with GET and HEAD.
    for (const path of AUTH_PATHS) {
      const answer = await fetch(`http://${host}${path}`, {
        method: 'PUT',
        headers: { Origin: ORIGIN },
      })
      expect(answer.status, path).toBe(405)
      expect(answer.headers.get('Allow'), path).not.toBe('GET, HEAD')
      expect(await answer.json(), path).toEqual({ error: 'method_not_allowed' })
    }
    const other = await fetch(`http://${host}/auth/unknown`, { method: 'PUT' })
    expect(other.headers.get('Allow')).toBe('GET, HEAD')
  })

  it('refuses composition on an already claimed HTTP server', async () => {
    const server = createServer(() => {})
    servers.push(server)
    const sessions = createGatewaySessions()
    const passwordHash = await hashGatewayPassword('fixture-password-long')
    expect(() =>
      attachPrivateGateway(server, {
        publicHost: 'synapse.example.test',
        publicOrigin: ORIGIN,
        sessions,
        accounts: [
          {
            username: 'alice',
            userId: 'alice',
            passwordHash,
          },
        ],
        hosts: new Map(),
        assets: new Map([['/', { content: '<html></html>', contentType: 'text/html' }]]),
      }),
    ).toThrow()
  })
})
