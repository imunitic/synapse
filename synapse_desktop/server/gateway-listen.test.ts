import { createServer, type Server } from 'node:net'
import { afterEach, describe, expect, it } from 'vitest'
import { errorCode, listenGateway, type ListenHooks } from './gateway-listen.ts'

const servers: Server[] = []

afterEach(async () => {
  process.exitCode = undefined
  await Promise.all(
    servers
      .splice(0)
      .map(
        (server) =>
          new Promise<void>((resolve) =>
            server.listening ? server.close(() => resolve()) : resolve(),
          ),
      ),
  )
})

function recorder() {
  const lines: string[] = []
  const exits: number[] = []
  const hooks: ListenHooks = {
    log: (line) => lines.push(line),
    fail: (line) => lines.push(line),
    exit: (code) => exits.push(code),
  }
  return { lines, exits, hooks }
}

function listening(server: Server): Promise<void> {
  return new Promise((resolve) =>
    server.listening ? resolve() : server.once('listening', resolve),
  )
}

describe('listenGateway', () => {
  it('reports a failed listen as a startup failure by its code', async () => {
    const taken = createServer()
    servers.push(taken)
    await new Promise<void>((resolve) => taken.listen(0, '127.0.0.1', resolve))
    const port = (taken.address() as { port: number }).port
    const { lines, exits, hooks } = recorder()
    const server = createServer()
    servers.push(server)
    const closed = new Promise<void>((resolve) => server.once('close', () => resolve()))
    listenGateway(server, port, '127.0.0.1', hooks)
    await closed
    expect(lines).toEqual(['private gateway startup failed: cannot listen: EADDRINUSE'])
    expect(process.exitCode).toBe(1)
    expect(exits).toEqual([])
  })

  it('ends the process on a listener error after listening, not reporting a bind failure', async () => {
    const { lines, exits, hooks } = recorder()
    const server = createServer()
    servers.push(server)
    listenGateway(server, 0, '127.0.0.1', hooks)
    await listening(server)
    const accept = Object.assign(new Error('fixture accept failure /secret/path'), {
      code: 'EMFILE',
    })
    server.emit('error', accept)
    server.emit('error', accept)
    expect(exits).toEqual([1, 1])
    expect(lines.slice(1)).toEqual([
      'private gateway listener failed: EMFILE',
      'private gateway listener failed: EMFILE',
    ])
    expect(lines.join('\n')).not.toContain('secret')
  })

  it('names an error by its code or class, never by its message', () => {
    expect(errorCode(Object.assign(new Error('x'), { code: 'ECONNRESET' }))).toBe('ECONNRESET')
    expect(errorCode(new RangeError('token abc'))).toBe('RangeError')
    expect(errorCode(Object.assign(new Error('x'), { code: 'not a code' }))).toBe('Error')
    expect(errorCode('text')).toBe('unknown error')
  })
})
