// Opt-in private gateway, loopback by default. No default accounts or secrets.
// An operator supplies an external JSON config and an already-built frontend.
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { resolve } from 'node:path'
import { attachPrivateGateway } from './gateway-private-entry.ts'
import { createAuthenticatedProxyServer } from './gateway-proxy-auth.ts'
import { createGatewaySessions, sessionPolicyFrom } from './gateway-sessions.ts'
import { installGatewayShutdown } from './gateway-shutdown.ts'
import { createSessionFile } from './gateway-session-file.ts'
import { loadViteProtectedAssets } from './gateway-vite-assets.ts'
import { validateConfig } from './private-gateway-config.ts'
import { privateGatewayBind, requireIngressProxy } from './private-gateway-bind.ts'

async function main(): Promise<void> {
  const path = process.env.SYNAPSE_PRIVATE_GATEWAY_CONFIG
  if (!path) throw new Error('SYNAPSE_PRIVATE_GATEWAY_CONFIG is required')
  const config = validateConfig(JSON.parse(await readFile(resolve(path), 'utf8')) as unknown)
  const bindAddress = privateGatewayBind(process.env)
  try {
    requireIngressProxy(bindAddress, config.trustedProxyAddresses)
  } catch {
    console.error('private gateway requires valid trusted proxy IPs for dedicated ingress')
    process.exitCode = 1
    return
  }
  if (bindAddress !== '127.0.0.1' && bindAddress !== '::1' && !config.proxyToken) {
    throw new Error('dedicated ingress requires proxy authentication')
  }
  const assets = await loadViteProtectedAssets(resolve(config.buildDirectory))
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
  const server = config.proxyToken
    ? createAuthenticatedProxyServer(dispatcher, config.proxyToken)
    : dispatcher
  const gateway = attachPrivateGateway(dispatcher, {
    publicHost: config.publicHost,
    publicOrigin: config.publicOrigin,
    sessions,
    accounts: config.accounts,
    trustedProxyAddresses: config.trustedProxyAddresses,
    hosts: new Map(config.hosts.map((host) => [host.userId, host])),
    assets,
  })
  server.once('error', () => {
    console.error('private gateway listener failed; check bind address and port')
    process.exitCode = 1
    server.close()
  })
  server.listen(config.port, bindAddress, () => {
    console.log(`private Synapse gateway listening on ${bindAddress}:${config.port}`)
  })
  // The listening server may be the proxy wrapper around the dispatcher; the
  // WebSocket relays were detached from both at upgrade and are ended apart.
  installGatewayShutdown({ server, disconnectAll: gateway.disconnectAll })
}

void main().catch(() => {
  console.error('private gateway startup failed; check configuration and frontend assets')
  process.exitCode = 1
})
