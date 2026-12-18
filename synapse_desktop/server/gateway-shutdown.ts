// Graceful stop of the private gateway on SIGTERM (docker stop) or SIGINT.
// The gateway runs as PID 1 in its container, where a signal without a handler
// is ignored: docker stop then waits its full timeout and kills the process.
// Logins are saved on every change, so nothing is left to write here.
import type { Server } from 'node:http'

export const SHUTDOWN_GRACE_MS = 2000

export interface GatewayShutdownOptions {
  readonly server: Server
  // Ends every relayed WebSocket connection.
  readonly disconnectAll: () => void
  readonly graceMs?: number
  // Injected for tests; the defaults are the real process.
  readonly signals?: { once(event: 'SIGTERM' | 'SIGINT', listener: () => void): unknown }
  readonly exit?: (code: number) => void
  readonly log?: (message: string) => void
}

export function installGatewayShutdown(options: GatewayShutdownOptions): void {
  const graceMs = options.graceMs ?? SHUTDOWN_GRACE_MS
  const exit = options.exit ?? ((code: number) => process.exit(code))
  const log = options.log ?? ((message: string) => console.log(message))
  const signals = options.signals ?? process
  let stopping = false
  const stop = (signal: string) => {
    if (stopping) return
    stopping = true
    log(`private gateway stopping on ${signal}`)
    // Stop accepting, end the relays, and leave as soon as the listener has
    // closed; whatever is still open when the grace runs out is cut.
    const forced = setTimeout(() => {
      options.server.closeAllConnections()
      exit(0)
    }, graceMs)
    forced.unref()
    options.server.close(() => {
      clearTimeout(forced)
      exit(0)
    })
    options.server.closeIdleConnections()
    options.disconnectAll()
  }
  signals.once('SIGTERM', () => stop('SIGTERM'))
  signals.once('SIGINT', () => stop('SIGINT'))
}
