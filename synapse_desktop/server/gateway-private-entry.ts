// Single HTTP dispatcher for the opt-in private PWA gateway.
// The caller owns the server lifecycle and HTTPS termination. No listener,
// user container or remote desktop host is started here.
import type { Server } from 'node:http'
import { attachSessionGateway, type SessionGatewayOptions } from './gateway-session-adapter.ts'
import {
  AUTH_PATHS,
  createGatewayHttpAuthHandler,
  type GatewayHttpAuthOptions,
} from './gateway-http-auth.ts'
import {
  createProtectedFrontendHandler,
  type ProtectedFrontendOptions,
} from './gateway-protected-frontend.ts'
import { createPasswordVerifier, type PasswordAccount } from './gateway-password-verifier.ts'
import { createTrustedPeerKey } from './gateway-trusted-peer.ts'
import { createGatewayLoginPageHandler } from './gateway-login-page.ts'
import { GATEWAY_HEALTH_PATH, handleGatewayHealth } from './gateway-health.ts'

export interface PrivateGatewayOptions
  extends
    Pick<SessionGatewayOptions, 'hosts' | 'recheckMs' | 'maxConnectionsPerUser'>,
    Pick<SessionGatewayOptions, 'heartbeatMs' | 'flowOptions'>,
    Pick<ProtectedFrontendOptions, 'assets'>,
    Pick<GatewayHttpAuthOptions, 'maxAttempts' | 'attemptWindowMs' | 'maxTrackedPeers'> {
  readonly publicHost: string
  readonly publicOrigin: string
  readonly sessions: SessionGatewayOptions['sessions'] & GatewayHttpAuthOptions['sessions']
  readonly accounts: readonly PasswordAccount[]
  readonly trustedProxyAddresses?: readonly string[]
}

// Returns what a shutdown needs: a way to end every relayed connection.
export function attachPrivateGateway(
  server: Server,
  options: PrivateGatewayOptions,
): { readonly disconnectAll: () => void } {
  // Multiple request listeners are invoked independently by Node. Do not
  // compose this dispatcher with a preexisting HTTP route handler.
  if (server.listenerCount('request') !== 0 || server.listenerCount('upgrade') !== 0) {
    throw new Error('private gateway requires an unclaimed HTTP server')
  }

  // Validate all operator configuration before registering any handlers.
  const verifyCredentials = createPasswordVerifier(options.accounts)
  const peerKey = createTrustedPeerKey(options.trustedProxyAddresses ?? [])
  const auth = createGatewayHttpAuthHandler({
    onLogout: (session) => disconnectSession(session),
    publicHost: options.publicHost,
    publicOrigin: options.publicOrigin,
    sessions: options.sessions,
    verifyCredentials,
    peerKey,
    maxAttempts: options.maxAttempts,
    attemptWindowMs: options.attemptWindowMs,
    maxTrackedPeers: options.maxTrackedPeers,
  })
  const loginPage = createGatewayLoginPageHandler(options.publicHost)
  const frontend = createProtectedFrontendHandler({
    publicHost: options.publicHost,
    sessions: options.sessions,
    assets: options.assets,
  })

  server.on('request', (request, response) => {
    // The auth handler's own list, so a route cannot be added to one and not the other.
    if (AUTH_PATHS.includes(request.url ?? '')) {
      auth(request, response)
      return
    }
    switch (request.url) {
      case GATEWAY_HEALTH_PATH:
        handleGatewayHealth(request, response)
        break
      case '/login':
      case '/login.js':
      case '/login.css':
        loginPage(request, response)
        break
      default:
        frontend(request, response)
        break
    }
  })

  const disconnectSession = attachSessionGateway(server, {
    publicHost: options.publicHost,
    publicOrigin: options.publicOrigin,
    hosts: options.hosts,
    sessions: options.sessions,
    recheckMs: options.recheckMs,
    maxConnectionsPerUser: options.maxConnectionsPerUser,
    heartbeatMs: options.heartbeatMs,
    flowOptions: options.flowOptions,
  })
  return { disconnectAll: disconnectSession.disconnectAll }
}
