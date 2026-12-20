import { createServer, get, type IncomingHttpHeaders, type Server } from 'node:http'
import { brotliDecompressSync, gunzipSync } from 'node:zlib'
import { afterEach, describe, expect, it } from 'vitest'
import { GATEWAY_HEALTH_PATH } from './gateway-health.ts'
import { AUTH_PATHS } from './gateway-http-auth.ts'
import { attachProtectedFrontend, PUBLIC_ICON_PATHS } from './gateway-protected-frontend.ts'
import { createGatewaySessions, sessionCookie } from './gateway-sessions.ts'

const servers: Server[] = []
// A bundle large enough to be compressed.
const APP_JS = 'export const value = "synapse";\n'.repeat(200)

async function fixture() {
  const server = createServer()
  servers.push(server)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('invalid test address')
  const host = `127.0.0.1:${address.port}`
  const sessions = createGatewaySessions()
  attachProtectedFrontend(server, {
    publicHost: host,
    sessions,
    assets: new Map([
      ['/', { content: '<html>Synapse</html>', contentType: 'text/html; charset=utf-8' }],
      ['/assets/main.js', { content: 'console.log("ok")', contentType: 'text/javascript' }],
      ['/assets/app-abc123.js', { content: APP_JS, contentType: 'text/javascript; charset=utf-8' }],
      ['/manifest.webmanifest', { content: '{}', contentType: 'application/manifest+json' }],
      ['/sw.js', { content: 'self.skipWaiting()', contentType: 'text/javascript; charset=utf-8' }],
      ['/favicon.ico', { content: Buffer.alloc(16), contentType: 'image/x-icon' }],
    ]),
  })
  return {
    sessions,
    host,
    request: (
      path: string,
      cookie?: string,
      method = 'GET',
      headers: Record<string, string> = {},
    ) =>
      fetch(`http://${host}${path}`, {
        method,
        headers: { ...(cookie ? { Cookie: cookie } : {}), ...headers },
      }),
  }
}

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

describe('protected PWA frontend assets', () => {
  it('refuses unauthenticated page, script, and manifest requests', async () => {
    const f = await fixture()
    expect((await f.request('/')).status).toBe(401)
    expect((await f.request('/assets/main.js')).status).toBe(401)
    expect((await f.request('/manifest.webmanifest')).status).toBe(401)
  })

  it('refuses the root files without a session and sends them no-cache with one', async () => {
    const f = await fixture()
    for (const path of ['/manifest.webmanifest', '/sw.js']) {
      const refused = await f.request(path)
      expect(refused.status).toBe(401)
      expect(refused.headers.get('cache-control')).toBe('no-store')
    }
    const cookie = sessionCookie(f.sessions.issue('alice').token).split(';')[0]
    const csp = (await f.request('/', cookie)).headers.get('content-security-policy')
    expect(csp).toContain("default-src 'self'")
    for (const path of ['/sw.js', '/manifest.webmanifest']) {
      const served = await f.request(path, cookie)
      expect(served.status).toBe(200)
      expect(served.headers.get('cache-control')).toBe('private, no-cache')
      expect(served.headers.get('content-security-policy')).toBe(csp)
    }
  })

  it('serves the app icons without a session, and nothing else beside them', async () => {
    const f = await fixture()
    const icon = await f.request('/favicon.ico')
    expect(icon.status).toBe(200)
    expect(icon.headers.get('content-type')).toBe('image/x-icon')
    expect(icon.headers.get('cache-control')).toBe('private, no-cache')
    // An icon path the build does not hold is not found, still without a session.
    expect((await f.request('/icon-192.png')).status).toBe(404)
    // A file next to the icons, or an icon name under another folder, keeps the login.
    for (const path of [
      '/sw.js',
      '/manifest.webmanifest',
      '/assets/favicon.ico',
      '/favicon.ico/',
    ]) {
      expect((await f.request(path)).status).toBe(401)
    }
    expect(PUBLIC_ICON_PATHS).not.toContain('/manifest.webmanifest')
    expect(PUBLIC_ICON_PATHS).not.toContain('/sw.js')
  })

  it('serves only allowlisted assets to an authenticated browser', async () => {
    const f = await fixture()
    const issued = f.sessions.issue('alice')
    const cookie = sessionCookie(issued.token).split(';')[0]
    const index = await f.request('/', cookie)
    expect(index.status).toBe(200)
    expect(await index.text()).toBe('<html>Synapse</html>')
    expect(index.headers.get('cache-control')).toBe('private, no-store')
    expect(index.headers.get('content-security-policy')).toBe(
      "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; base-uri 'none'; object-src 'none'; frame-ancestors 'none'",
    )
    expect((await f.request('/assets/main.js', cookie)).status).toBe(200)
    expect((await f.request('/manifest.webmanifest', cookie)).status).toBe(200)
    expect((await f.request('/private-key', cookie)).status).toBe(404)
    expect((await f.request('/auth/unknown', cookie)).status).toBe(404)
    expect((await f.request('/api/unexpected', cookie)).status).toBe(404)
    const head = await f.request('/', cookie, 'HEAD')
    expect(head.status).toBe(200)
    expect(await head.text()).toBe('')
    const posted = await f.request('/', cookie, 'POST')
    expect(posted.status).toBe(405)
    expect(posted.headers.get('Allow')).toBe('GET, HEAD')
    f.sessions.revoke(issued.token)
    expect((await f.request('/', cookie)).status).toBe(401)
  })

  it('rejects path traversal and encoded path variants', async () => {
    const f = await fixture()
    const issued = f.sessions.issue('alice')
    const cookie = sessionCookie(issued.token).split(';')[0]
    expect((await f.request('/%2e%2e/secret', cookie)).status).toBe(404)
    expect((await f.request('/assets%2fmain.js', cookie)).status).toBe(404)
    expect((await f.request('/assets/main.js?debug=1', cookie)).status).toBe(404)
  })

  it('rejects invalid or reserved manifest entries at attachment time', () => {
    // Every route of the auth handler and the health check, from their own definitions.
    for (const path of [
      ...AUTH_PATHS,
      GATEWAY_HEALTH_PATH,
      '/../secret',
      '/api/secret',
      '/a%2fb',
      '//evil',
    ]) {
      const server = createServer()
      expect(() =>
        attachProtectedFrontend(server, {
          publicHost: 'synapse.example.test',
          sessions: createGatewaySessions(),
          assets: new Map([
            ['/', { content: 'index', contentType: 'text/html' }],
            [path, { content: 'bad', contentType: 'text/plain' }],
          ]),
        }),
      ).toThrow()
    }
  })
})

// The raw answer, not decompressed as fetch does.
function raw(host: string, path: string, headers: Record<string, string>) {
  const [hostname, port] = host.split(':')
  return new Promise<{ status: number; headers: IncomingHttpHeaders; body: Buffer }>(
    (resolve, reject) => {
      const request = get({ hostname, port: Number(port), path, headers }, (response) => {
        const chunks: Buffer[] = []
        response.on('data', (chunk: Buffer) => chunks.push(chunk))
        response.on('end', () =>
          resolve({
            status: response.statusCode ?? 0,
            headers: response.headers,
            body: Buffer.concat(chunks),
          }),
        )
      })
      request.on('error', reject)
    },
  )
}

describe('caching and compression of protected assets', () => {
  async function signedIn() {
    const f = await fixture()
    const cookie = sessionCookie(f.sessions.issue('alice').token).split(';')[0] ?? ''
    return { ...f, cookie }
  }

  it('lets the browser keep a hashed asset, compressed as it accepts', async () => {
    const f = await signedIn()
    const answer = await raw(f.host, '/assets/app-abc123.js', {
      Cookie: f.cookie,
      'Accept-Encoding': 'gzip, br',
    })
    expect(answer.status).toBe(200)
    expect(answer.headers['cache-control']).toBe('private, max-age=31536000, immutable')
    expect(answer.headers['content-encoding']).toBe('br')
    expect(answer.headers.vary).toBe('Accept-Encoding')
    expect(answer.headers.etag).toMatch(/^"[A-Za-z0-9_-]{43}-br"$/)
    expect(Number(answer.headers['content-length'])).toBe(answer.body.length)
    expect(brotliDecompressSync(answer.body).toString()).toBe(APP_JS)

    const gzip = await raw(f.host, '/assets/app-abc123.js', {
      Cookie: f.cookie,
      'Accept-Encoding': 'gzip, br;q=0',
    })
    expect(gzip.headers['content-encoding']).toBe('gzip')
    expect(gunzipSync(gzip.body).toString()).toBe(APP_JS)

    const plain = await raw(f.host, '/assets/app-abc123.js', { Cookie: f.cookie })
    expect(plain.headers['content-encoding']).toBeUndefined()
    expect(plain.body.toString()).toBe(APP_JS)
  })

  it('answers 304 to a kept copy, only to a signed-in browser', async () => {
    const f = await signedIn()
    const first = await raw(f.host, '/assets/app-abc123.js', {
      Cookie: f.cookie,
      'Accept-Encoding': 'br',
    })
    const etag = String(first.headers.etag)
    const again = await raw(f.host, '/assets/app-abc123.js', {
      Cookie: f.cookie,
      'Accept-Encoding': 'br',
      'If-None-Match': etag,
    })
    expect(again.status).toBe(304)
    expect(again.body.length).toBe(0)
    expect(again.headers.etag).toBe(etag)
    // Without the login, a kept copy is no reason to answer anything but 401.
    const signedOut = await raw(f.host, '/assets/app-abc123.js', { 'If-None-Match': etag })
    expect(signedOut.status).toBe(401)
    expect(signedOut.headers['cache-control']).toBe('no-store')
  })

  it('never lets the browser keep the page, which names the current build', async () => {
    const f = await signedIn()
    const page = await raw(f.host, '/', { Cookie: f.cookie, 'Accept-Encoding': 'br' })
    expect(page.status).toBe(200)
    expect(page.headers['cache-control']).toBe('private, no-store')
    expect(page.headers.etag).toBeUndefined()
    const asked = await raw(f.host, '/', { Cookie: f.cookie, 'If-None-Match': '*' })
    expect(asked.status).toBe(200)
  })

  it('sends a small file as it is', async () => {
    const f = await signedIn()
    const small = await raw(f.host, '/assets/main.js', {
      Cookie: f.cookie,
      'Accept-Encoding': 'br',
    })
    expect(small.headers['content-encoding']).toBeUndefined()
    expect(small.headers.vary).toBeUndefined()
    expect(small.body.toString()).toBe('console.log("ok")')
  })
})
