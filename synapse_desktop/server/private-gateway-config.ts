// The private gateway's JSON configuration, checked before the gateway listens.
// Every refusal is a fixed message that names the rule, never a value from the
// file: the file holds password hashes and backend tokens.
import type { GatewayHost } from './gateway.ts'
import type { PasswordAccount } from './gateway-password-verifier.ts'
import { sessionPolicyFrom, type SessionPolicy } from './gateway-sessions.ts'
import { isPrivateBackendUrl } from './private-network-bind.ts'

export interface PrivateGatewayConfig {
  readonly port: number
  readonly publicHost: string
  readonly publicOrigin: string
  readonly buildDirectory: string
  readonly trustedProxyAddresses?: readonly string[]
  readonly proxyToken?: string
  readonly accounts: PasswordAccount[]
  readonly hosts: GatewayHost[]
  // Optional login durations; defaults in DEFAULT_SESSION_POLICY.
  readonly sessionPolicy?: SessionPolicy
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)

const isText = (value: unknown): value is string => typeof value === 'string' && value !== ''

const parsedUrl = (value: string): URL | null => {
  try {
    return new URL(value)
  } catch {
    return null
  }
}

// Checks the shape and types of every field, then the rules between them.
// The password verifier checks account names and hashes; the proxy wrapper
// checks the proxy token's format.
export function validateConfig(value: unknown): PrivateGatewayConfig {
  if (!isRecord(value)) throw new Error('invalid private gateway configuration')
  const { port, publicHost, publicOrigin, buildDirectory, accounts, hosts } = value
  if (typeof port !== 'number' || !Number.isSafeInteger(port) || port < 1 || port > 65535) {
    throw new Error('invalid private gateway port')
  }
  const origin = isText(publicOrigin) ? parsedUrl(publicOrigin) : null
  if (
    !isText(publicHost) ||
    !origin ||
    origin.protocol !== 'https:' ||
    origin.origin !== publicOrigin ||
    origin.host !== publicHost
  ) {
    throw new Error('private gateway requires an exact HTTPS public Origin')
  }
  if (!isText(buildDirectory)) throw new Error('private gateway build directory required')
  if (!Array.isArray(accounts) || !Array.isArray(hosts)) {
    throw new Error('private gateway accounts and hosts required')
  }
  for (const account of accounts as unknown[]) {
    if (
      !isRecord(account) ||
      typeof account.username !== 'string' ||
      typeof account.userId !== 'string' ||
      typeof account.passwordHash !== 'string'
    ) {
      throw new Error('each gateway account requires a username, user ID and password hash')
    }
  }
  for (const host of hosts as unknown[]) {
    if (
      !isRecord(host) ||
      !isText(host.userId) ||
      !isText(host.backend) ||
      !isText(host.backendToken) ||
      !isText(host.backendOrigin)
    ) {
      throw new Error(
        'each private host requires a user ID, backend, backend token and backend origin',
      )
    }
  }
  if (hosts.length !== accounts.length) {
    throw new Error('each gateway account requires an isolated private host')
  }
  const { trustedProxyAddresses, proxyToken } = value
  if (
    trustedProxyAddresses !== undefined &&
    (!Array.isArray(trustedProxyAddresses) ||
      trustedProxyAddresses.some((address) => typeof address !== 'string'))
  ) {
    throw new Error('trusted proxy addresses must be an array of strings')
  }
  if (proxyToken !== undefined && typeof proxyToken !== 'string') {
    throw new Error('proxy token must be a string')
  }
  const config = value as unknown as PrivateGatewayConfig
  const accountIds = new Set(config.accounts.map((account) => account.userId))
  const hostIds = new Set(config.hosts.map((host) => host.userId))
  if (
    accountIds.size !== config.accounts.length ||
    hostIds.size !== config.hosts.length ||
    [...accountIds].some((userId) => !hostIds.has(userId))
  ) {
    throw new Error('gateway account and private host IDs must match exactly')
  }
  const backendTokens = new Set<string>()
  const backendEndpoints = new Set<string>()
  for (const host of config.hosts) {
    const backend = parsedUrl(host.backend)
    // The authority on allowed backends; `targetUrl` in gateway.ts only rechecks the URL shape.
    if (!backend || !isPrivateBackendUrl(backend)) {
      throw new Error('private host must use a loopback or RFC1918 IPv4 backend')
    }
    if (backendTokens.has(host.backendToken) || backendEndpoints.has(backend.href)) {
      throw new Error('private hosts require distinct backend endpoints and tokens')
    }
    backendTokens.add(host.backendToken)
    backendEndpoints.add(backend.href)
  }
  // Refuse a bad policy before listening.
  sessionPolicyFrom(config.sessionPolicy)
  return config
}
