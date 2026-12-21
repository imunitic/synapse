// Opt-in private gateway, loopback by default. No default accounts or secrets.
// An operator supplies an external JSON config and an already-built frontend.
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { resolve } from 'node:path'
import { errorCode, listenGateway } from './gateway-listen.ts'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { createAuthenticatedProxyServer } from './gateway-proxy-auth.ts'
import { createGatewaySessions, sessionPolicyFrom } from './gateway-sessions.ts'
import { installGatewayShutdown } from './gateway-shutdown.ts'
import { StartupError, startupMessage, startupStep } from './gateway-startup-error.ts'
import { createSessionFile } from './gateway-session-file.ts'
import { loadViteProtectedAssets } from './gateway-vite-assets.ts'
import { validateConfig } from './private-gateway-config.ts'
import { privateGatewayBind, requireIngressProxy } from './private-gateway-bind.ts'

// The port compose.private-staging.yml publishes and its healthcheck and live-deploy.sh use.
const CONTAINER_PORT = 5180

async function main(): Promise<void> {
  const path = process.env.SYNAPSE_PRIVATE_GATEWAY_CONFIG
  if (!path) throw new StartupError('SYNAPSE_PRIVATE_GATEWAY_CONFIG is required')
  const text = await startupStep('cannot read the gateway config file', 'code', () =>
    readFile(resolve(path), 'utf8'),
  )
  // A parse error quotes the text, which holds password hashes and tokens: it is not shown.
  const parsed = await startupStep(
    'the gateway config file is not valid JSON',
    'none',
    () => JSON.parse(text) as unknown,
  )
  const config = await startupStep('invalid gateway config', 'message', () =>
    validateConfig(parsed),
  )
  const bindAddress = await startupStep('invalid gateway bind', 'message', () =>
    privateGatewayBind(process.env),
  )
  await startupStep('invalid gateway ingress', 'message', () =>
    requireIngressProxy(bindAddress, config.trustedProxyAddresses),
  )
  // privateGatewayBind returns 127.0.0.1 or a private IPv4 ingress address, never another loopback.
  if (bindAddress !== '127.0.0.1' && !config.proxyToken) {
    throw new StartupError(
      'invalid gateway ingress: dedicated ingress requires proxy authentication',
    )
  }
  // Compose publishes, health-checks and verifies the container's gateway on this port only.
  if (bindAddress !== '127.0.0.1' && config.port !== CONTAINER_PORT) {
    throw new StartupError(
      `invalid gateway ingress: a container gateway listens on port ${CONTAINER_PORT}`,
    )
  }
  const assets = await startupStep('cannot load the frontend build', 'message', () =>
    loadViteProtectedAssets(resolve(config.buildDirectory)),
  )
  // A login records a digest of its account's password hash, so that
  // changing the password ends the logins kept across a restart.
  const fingerprints = new Map(
    config.accounts.map((account) => [
      account.userId,
      createHash('sha256').update(account.passwordHash).digest('hex'),
    ]),
  )
  const sessionFile = process.env.SYNAPSE_PRIVATE_GATEWAY_SESSION_FILE
  const sessions = createGatewaySessions({
    policy: sessionPolicyFrom(config.sessionPolicy),
    credentialFingerprint: (userId) => fingerprints.get(userId) ?? null,
    ...(sessionFile ? { persistence: createSessionFile(resolve(sessionFile)) } : {}),
  })
  const dispatcher = createServer()
  // These checks (password hashes, account names, the proxy token and addresses, the host map)
  // fail with fixed messages that hold nothing read from the config.
  const { server, gateway } = await startupStep(
    'invalid gateway accounts or proxy settings',
    'message',
    () => ({
      server: config.proxyToken
        ? createAuthenticatedProxyServer(dispatcher, config.proxyToken)
        : dispatcher,
      gateway: attachPrivateGateway(dispatcher, {
        publicHost: config.publicHost,
        publicOrigin: config.publicOrigin,
        sessions,
        accounts: config.accounts,
        trustedProxyAddresses: config.trustedProxyAddresses,
        hosts: new Map(config.hosts.map((host) => [host.userId, host])),
        assets,
      }),
    }),
  )
  listenGateway(server, config.port, bindAddress)
  // The listening server may be the proxy wrapper around the dispatcher; the
  // WebSocket relays were detached from both at upgrade and are ended apart.
  installGatewayShutdown({ server, disconnectAll: gateway.disconnectAll })
}

// Last resort: an error nothing handled ends the process with a line and exit code 1, so the
// container's restart policy brings the gateway back for both users.
process.on('uncaughtException', (error) => {
  console.error(`private gateway stopped on an unhandled error: ${errorCode(error)}`)
  process.exit(1)
})

void main().catch((error: unknown) => {
  console.error(startupMessage(error))
  process.exitCode = 1
})
