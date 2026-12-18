// Starts the private gateway's listener. A failed listen is a startup failure: it is reported,
// the exit code is set and the server closed. An error after listening (such as EMFILE when
// accepting a connection) ends the process, so the container's restart policy starts a gateway
// that accepts connections again, instead of one left running without a listener.
import type { Server } from 'node:net'

export interface ListenHooks {
  readonly log: (line: string) => void
  readonly fail: (line: string) => void
  readonly exit: (code: number) => void
}

const processHooks: ListenHooks = {
  log: (line) => console.log(line),
  fail: (line) => console.error(line),
  exit: (code) => process.exit(code),
}

// An error's code, or its class name: its message may quote a value, so it is not printed.
export function errorCode(error: unknown): string {
  const code = (error as { code?: unknown } | null)?.code
  if (typeof code === 'string' && /^[A-Z][A-Z0-9_]*$/.test(code)) return code
  return error instanceof Error ? error.name : 'unknown error'
}

export function listenGateway(
  server: Server,
  port: number,
  address: string,
  hooks: ListenHooks = processHooks,
): void {
  const listenFailed = (error: Error) => {
    hooks.fail(`private gateway startup failed: cannot listen: ${errorCode(error)}`)
    process.exitCode = 1
    server.close()
  }
  server.once('error', listenFailed)
  server.listen(port, address, () => {
    server.off('error', listenFailed)
    server.on('error', (error) => {
      hooks.fail(`private gateway listener failed: ${errorCode(error)}`)
      hooks.exit(1)
    })
    hooks.log(`private Synapse gateway listening on ${address}:${port}`)
  })
}
