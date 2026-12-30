import { createServer, request as httpRequest, type Server } from 'node:http'
import { afterEach, describe, expect, it } from 'vitest'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { hashGatewayPassword } from './gateway-password-verifier.ts'
import { createGatewaySessions } from './gateway-sessions.ts'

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

interface RawResponse {
  readonly status: number
  readonly headers: Record<string, string | string[] | undefined>
  readonly body: string
}

function raw(port: number, method: string, path: string, host: string): Promise<RawResponse> {
  return new Promise((resolve, reject) => {
    const req = httpRequest(
      { host: '127.0.0.1', port, method, path, headers: { Host: host } },
      (res) => {
        let body = ''
        res.setEncoding('utf8')
        res.on('data', (chunk: string) => (body += chunk))
        res.on('end', () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body }))
      },
    )
    req.on('error', reject)
    req.end()
  })
}

async function startGateway(): Promise<number> {
  const server = createServer()
  servers.push(server)
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('invalid test address')
  attachPrivateGateway(server, {
    publicHost: 'synapse.example.test',
    publicOrigin: 'https://synapse.example.test',
    sessions: createGatewaySessions(),
    accounts: [
      {
        username: 'alice',
        userId: 'alice-id',
        passwordHash: await hashGatewayPassword('fixture-password-long'),
      },
    ],
    hosts: new Map(),
    assets: new Map([['/', { content: '<html>private</html>', contentType: 'text/html' }]]),
  })
  return address.port
}

describe('private gateway health endpoint', () => {
  it('answers without a login and whatever the Host, revealing nothing else', async () => {
    const port = await startGateway()
    for (const host of ['synapse.example.test', '172.29.103.2:5180', 'other.example']) {
      const response = await raw(port, 'GET', '/healthz', host)
      expect(response.status).toBe(200)
      expect(response.body).toBe('{"status":"ok"}')
      expect(response.headers['content-type']).toBe('application/json; charset=utf-8')
      expect(response.headers['cache-control']).toBe('no-store')
      expect(response.headers['set-cookie']).toBeUndefined()
    }
    const head = await raw(port, 'HEAD', '/healthz', 'other.example')
    expect(head.status).toBe(200)
    expect(head.body).toBe('')
  })

  it('answers only GET and HEAD on the exact path', async () => {
    const port = await startGateway()
    const post = await raw(port, 'POST', '/healthz', 'synapse.example.test')
    expect(post.status).toBe(405)
    expect(post.headers.allow).toBe('GET, HEAD')
    for (const path of ['/healthz/', '/healthz/x', '/healthz?x=1', '/HEALTHZ']) {
      const response = await raw(port, 'GET', path, 'synapse.example.test')
      expect(response.status).not.toBe(200)
      expect(response.body).not.toContain('status')
    }
  })

  it('cannot be shadowed by a protected frontend asset', async () => {
    const server = createServer()
    servers.push(server)
    const passwordHash = await hashGatewayPassword('fixture-password-long')
    expect(() =>
      attachPrivateGateway(server, {
        publicHost: 'synapse.example.test',
        publicOrigin: 'https://synapse.example.test',
        sessions: createGatewaySessions(),
        accounts: [{ username: 'alice', userId: 'alice-id', passwordHash }],
        hosts: new Map(),
        assets: new Map([
          ['/', { content: '<html></html>', contentType: 'text/html' }],
          ['/healthz', { content: 'x', contentType: 'text/plain' }],
        ]),
      }),
    ).toThrow('invalid protected frontend manifest')
  })
})
