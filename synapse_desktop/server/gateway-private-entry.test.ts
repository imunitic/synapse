import { createServer, type Server } from 'node:http'
import { afterEach, describe, expect, it } from 'vitest'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { AUTH_PATHS } from './gateway-http-auth.ts'
import { hashGatewayPassword } from './gateway-password-verifier.ts'
import { createGatewaySessions } from './gateway-sessions.ts'

const ORIGIN = 'https://synapse.example.test'
const PASSWORD = 'fixture-password-long'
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

// One composed gateway on a loopback port, with one account and two app files.
async function gateway() {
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
      { username: 'alice', userId: 'alice', passwordHash: await hashGatewayPassword(PASSWORD) },
    ],
    hosts: new Map(),
    assets: new Map([
      ['/', { content: '<html>private</html>', contentType: 'text/html' }],
      ['/assets/app.js', { content: 'console.log("private")', contentType: 'text/javascript' }],
    ]),
  })
  const request = (path: string, options: RequestInit = {}) =>
    fetch(`http://${host}${path}`, options)
  // Signs in and gives the cookie to send.
  const signIn = async () => {
    const login = await request('/auth/session', {
      method: 'POST',
      headers: { Origin: ORIGIN, 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: 'alice', password: PASSWORD }),
    })
    expect(login.status).toBe(200)
    return (login.headers.get('set-cookie') ?? '').split(';')[0] ?? ''
  }
  return { server, host, request, signIn }
}

describe('private PWA gateway HTTP composition', () => {
  it('has a single request listener and a single upgrade listener', async () => {
    const { server } = await gateway()
    expect(server.listenerCount('request')).toBe(1)
    expect(server.listenerCount('upgrade')).toBe(1)
  })

  it('serves the public sign-in page, its script and its stylesheet', async () => {
    const { request } = await gateway()
    const page = await request('/login')
    expect(page.status).toBe(200)
    const html = await page.text()
    expect(html).toContain('id="login-form"')
    // "Remember me" is offered and off by default.
    expect(html).toContain('<input id="remember" name="remember" type="checkbox">')
    // It says that either kind of login outlives the browser.
    expect(html).toContain('stays signed in after the browser closes')
    expect(page.headers.get('content-security-policy')).toContain("default-src 'none'")
    const script = await request('/login.js')
    expect(script.status).toBe(200)
    const scriptText = await script.text()
    expect(scriptText).toContain("fetch('/auth/session'")
    expect(scriptText).toContain('JSON.stringify({ username, password, remember })')
    // Nothing of whoever used the browser before stays after a sign-in.
    expect(scriptText).toContain('sessionStorage.clear()')
    expect(scriptText).toContain('localStorage.clear()')
    expect((await request('/login.css')).status).toBe(200)
  })

  it('refuses another method or a query on the sign-in page', async () => {
    const { request } = await gateway()
    expect((await request('/login', { method: 'POST' })).status).toBe(405)
    expect((await request('/login?next=//other.example')).status).toBe(404)
  })

  it('refuses the app before sign-in, sending a page navigation to the login page', async () => {
    const { request } = await gateway()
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
  })

  it('serves the app and the login status once signed in, to each sign-in', async () => {
    const { request, signIn } = await gateway()
    await signIn()
    const cookie = await signIn()
    expect((await request('/', { headers: { Cookie: cookie } })).status).toBe(200)
    expect((await request('/assets/app.js', { headers: { Cookie: cookie } })).status).toBe(200)
    expect(
      (await request('/auth/me', { headers: { Origin: ORIGIN, Cookie: cookie } })).status,
    ).toBe(200)
  })

  it('refuses the app again after sign-out', async () => {
    const { request, signIn } = await gateway()
    const cookie = await signIn()
    const logout = await request('/auth/logout', {
      method: 'POST',
      headers: { Origin: ORIGIN, Cookie: cookie },
    })
    expect(logout.status).toBe(200)
    expect((await request('/', { headers: { Cookie: cookie } })).status).toBe(401)
    expect((await request('/auth/unknown', { headers: { Cookie: cookie } })).status).toBe(401)
  })

  it('sends every auth route, and only those, to the auth handler', async () => {
    const { request } = await gateway()
    // A method no auth route takes: the auth handler answers 405 in JSON with its own Allow,
    // where the frontend would answer a plain 405 with GET and HEAD.
    for (const path of AUTH_PATHS) {
      const answer = await request(path, { method: 'PUT', headers: { Origin: ORIGIN } })
      expect(answer.status, path).toBe(405)
      expect(answer.headers.get('Allow'), path).not.toBe('GET, HEAD')
      expect(await answer.json(), path).toEqual({ error: 'method_not_allowed' })
    }
    const other = await request('/auth/unknown', { method: 'PUT' })
    expect(other.headers.get('Allow')).toBe('GET, HEAD')
  })

  it('refuses composition on an already claimed HTTP server', async () => {
    const server = createServer(() => {})
    servers.push(server)
    const passwordHash = await hashGatewayPassword(PASSWORD)
    expect(() =>
      attachPrivateGateway(server, {
        publicHost: 'synapse.example.test',
        publicOrigin: ORIGIN,
        sessions: createGatewaySessions(),
        accounts: [{ username: 'alice', userId: 'alice', passwordHash }],
        hosts: new Map(),
        assets: new Map([['/', { content: '<html></html>', contentType: 'text/html' }]]),
      }),
    ).toThrow()
  })
})
