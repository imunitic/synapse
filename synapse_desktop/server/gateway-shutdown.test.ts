import { EventEmitter } from 'node:events'
import { createServer, request } from 'node:http'
import { describe, expect, it } from 'vitest'
import { installGatewayShutdown } from './gateway-shutdown.ts'
import { nextEvent, within } from './gateway-test-waits.ts'

const GRACE_MS = 100

async function listening() {
  const server = createServer((_request, response) => {
    // Never answers, as a stalled request would.
    void response
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('missing test port')
  return { server, port: address.port }
}

// The exit code the shutdown passes, once it does.
function exited() {
  let resolve: (code: number) => void = () => {}
  const done = new Promise<number>((r) => (resolve = r))
  return { done, exit: (code: number) => resolve(code) }
}

describe('installGatewayShutdown', () => {
  it('stops listening, ends the relays and exits 0 on SIGTERM', async () => {
    const { server, port } = await listening()
    const signals = new EventEmitter()
    const exit = exited()
    const messages: string[] = []
    let disconnected = 0
    installGatewayShutdown({
      server,
      disconnectAll: () => disconnected++,
      signals,
      exit: exit.exit,
      log: (message) => messages.push(message),
    })
    signals.emit('SIGTERM')
    expect(await exit.done).toBe(0)
    expect(disconnected).toBe(1)
    expect(server.listening).toBe(false)
    expect(messages).toEqual(['private gateway stopping on SIGTERM'])
    // A second signal changes nothing.
    signals.emit('SIGINT')
    expect(disconnected).toBe(1)
    await expect(
      new Promise((resolve, reject) => {
        const req = request({ host: '127.0.0.1', port }, resolve)
        req.on('error', reject)
        req.end()
      }),
    ).rejects.toThrow()
  })

  it('cuts a stalled request when the grace runs out', async () => {
    const { server, port } = await listening()
    const arrived = nextEvent(server, 'request', 2000, 'the stalled request never arrived')
    const signals = new EventEmitter()
    const exit = exited()
    installGatewayShutdown({
      server,
      disconnectAll: () => {},
      graceMs: GRACE_MS,
      signals,
      exit: exit.exit,
      log: () => {},
    })
    const stalled = new Promise<string>((resolve) => {
      const req = request({ host: '127.0.0.1', port }, () => resolve('answered'))
      req.on('error', () => resolve('cut'))
      req.end()
    })
    // Waits for the request to be in the server, not for a guessed time.
    await arrived
    const started = Date.now()
    signals.emit('SIGINT')
    expect(await exit.done).toBe(0)
    expect(Date.now() - started).toBeLessThan(within(GRACE_MS))
    expect(await stalled).toBe('cut')
  })
})
