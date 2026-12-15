import { createServer, request } from 'node:http'
import { connect } from 'node:net'
import { describe, expect, it } from 'vitest'
import { createAuthenticatedProxyServer } from './gateway-proxy-auth.ts'

const token = 'a'.repeat(64)

describe('authenticated proxy ingress', () => {
  it('rejects invalid configuration', () => {
    expect(() => createAuthenticatedProxyServer(createServer(), 'short')).toThrow()
  })

  it('authenticates HTTP and upgrades before dispatch and strips the credential', async () => {
    const dispatcher = createServer()
    let dispatched = 0
    dispatcher.on('request', (req, res) => {
      dispatched++
      expect(req.headers['x-synapse-proxy-token']).toBeUndefined()
      const rawHeaders = req.rawHeaders.map((part) => part.toLowerCase())
      expect(rawHeaders).not.toContain('x-synapse-proxy-token')
      res.writeHead(204).end()
    })
    dispatcher.on('upgrade', (req, socket) => {
      dispatched++
      expect(req.headers['x-synapse-proxy-token']).toBeUndefined()
      const response = 'HTTP/1.1 101 Switching Protocols\r\n'
      socket.end(response + 'Connection: Upgrade\r\nUpgrade: websocket\r\n\r\n')
    })
    const server = createAuthenticatedProxyServer(dispatcher, token)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('missing test port')
    const port = address.port
    const http = (headers: Record<string, string | string[]> = {}) =>
      new Promise<number>((resolve, reject) => {
        const req = request({ host: '127.0.0.1', port, headers }, (res) => {
          res.resume()
          resolve(res.statusCode ?? 0)
        })
        req.on('error', reject)
        req.end()
      })
    const upgrade = (credential?: string) =>
      new Promise<string>((resolve, reject) => {
        const socket = connect(port, '127.0.0.1', () => {
          socket.end(
            'GET / HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n' +
              (credential ? `X-Synapse-Proxy-Token: ${credential}\r\n` : '') +
              '\r\n',
          )
        })
        let result = ''
        socket.setEncoding('utf8')
        socket.on('data', (chunk) => (result += chunk))
        socket.on('end', () => resolve(result))
        socket.on('error', reject)
      })
    try {
      expect(await http({ 'x-forwarded-for': '192.0.2.1' })).toBe(403)
      expect(await http({ 'x-synapse-proxy-token': 'b'.repeat(64) })).toBe(403)
      expect(await http({ 'x-synapse-proxy-token': [token, token] })).toBe(403)
      expect(await upgrade()).toContain('403 Forbidden')
      expect(dispatched).toBe(0)
      expect(await http({ 'x-synapse-proxy-token': token })).toBe(204)
      expect(await upgrade(token)).toContain('101 Switching Protocols')
      expect(dispatched).toBe(2)
    } finally {
      await new Promise<void>((resolve, reject) =>
        server.close((error) => (error ? reject(error) : resolve())),
      )
    }
  })
})

describe('authenticated proxy ingress refused upgrade', () => {
  it('survives a client resetting the connection while the refusal is written', async () => {
    const server = createAuthenticatedProxyServer(createServer(), token)
    // Runs before the wrapper's own handler; the reset lands after the 403 is queued.
    const reset = new Promise<void>((resolve) => {
      server.prependOnceListener('upgrade', (_request, socket) => {
        queueMicrotask(() => {
          socket.destroy(new Error('fixture connection reset'))
          resolve()
        })
      })
    })
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('missing test port')
    const raw = connect(address.port, '127.0.0.1')
    raw.on('error', () => raw.destroy())
    try {
      raw.write(
        'GET / HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n',
      )
      await reset
      const status = await new Promise<number>((resolve, reject) => {
        const req = request({ host: '127.0.0.1', port: address.port, path: '/healthz' }, (res) => {
          res.resume()
          resolve(res.statusCode ?? 0)
        })
        req.on('error', reject)
        req.end()
      })
      expect(status).toBe(200)
    } finally {
      raw.destroy()
      await new Promise<void>((resolve) => server.close(() => resolve()))
    }
  })
})

describe('authenticated proxy ingress health endpoint', () => {
  it('answers /healthz without the proxy credential and dispatches nothing', async () => {
    const dispatcher = createServer()
    let dispatched = 0
    dispatcher.on('request', (_req, res) => {
      dispatched++
      res.writeHead(204).end()
    })
    const server = createAuthenticatedProxyServer(dispatcher, token)
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    if (!address || typeof address === 'string') throw new Error('missing test port')
    const get = (path: string, method = 'GET') =>
      new Promise<{ status: number; body: string }>((resolve, reject) => {
        const req = request({ host: '127.0.0.1', port: address.port, path, method }, (res) => {
          let body = ''
          res.setEncoding('utf8')
          res.on('data', (chunk: string) => (body += chunk))
          res.on('end', () => resolve({ status: res.statusCode ?? 0, body }))
        })
        req.on('error', reject)
        req.end()
      })
    try {
      expect(await get('/healthz')).toEqual({ status: 200, body: '{"status":"ok"}' })
      expect((await get('/healthz', 'POST')).status).toBe(405)
      expect((await get('/healthz/x')).status).toBe(403)
      expect((await get('/healthz?x=1')).status).toBe(403)
      expect((await get('/')).status).toBe(403)
      expect(dispatched).toBe(0)
    } finally {
      server.closeAllConnections()
      await new Promise<void>((resolve) => server.close(() => resolve()))
    }
  })
})
