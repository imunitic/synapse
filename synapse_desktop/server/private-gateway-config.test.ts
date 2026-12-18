import { describe, expect, it } from 'vitest'
import { validateConfig } from './private-gateway-config.ts'

// The password verifier checks hashes; any string passes here.
const valid = () => ({
  port: 5180,
  publicHost: 'synapse.example.test',
  publicOrigin: 'https://synapse.example.test',
  buildDirectory: '/opt/synapse/dist',
  trustedProxyAddresses: ['172.29.103.10'],
  proxyToken: 'a'.repeat(64),
  accounts: [
    { username: 'alice', userId: 'alice', passwordHash: 'hash-a' },
    { username: 'bob', userId: 'bob', passwordHash: 'hash-b' },
  ],
  hosts: [
    {
      userId: 'alice',
      backend: 'http://172.29.101.2:5174',
      backendToken: 'token-a',
      backendOrigin: 'http://gateway.internal',
    },
    {
      userId: 'bob',
      backend: 'http://172.29.102.2:5174',
      backendToken: 'token-b',
      backendOrigin: 'http://gateway.internal',
    },
  ],
})

type Config = ReturnType<typeof valid>
const host = (config: Config, index: number) => config.hosts[index] as Record<string, unknown>
const account = (config: Config, index: number) => config.accounts[index] as Record<string, unknown>

describe('validateConfig', () => {
  it('accepts a complete configuration and returns it', () => {
    const config = valid()
    expect(validateConfig(config)).toBe(config)
    // A loopback gateway needs neither proxy addresses nor a proxy token.
    const loopback: Partial<Config> = valid()
    delete loopback.trustedProxyAddresses
    delete loopback.proxyToken
    expect(validateConfig(loopback)).toEqual(loopback)
  })

  const refusals: [string, (config: Config) => unknown, string][] = [
    ['not an object', () => [], 'invalid private gateway configuration'],
    ['null', () => null, 'invalid private gateway configuration'],
    ['port as text', (c) => ({ ...c, port: '5180' }), 'invalid private gateway port'],
    ['port out of range', (c) => ({ ...c, port: 70000 }), 'invalid private gateway port'],
    ['origin as a number', (c) => ({ ...c, publicOrigin: 1 }), 'exact HTTPS public Origin'],
    ['origin not a URL', (c) => ({ ...c, publicOrigin: 'nope' }), 'exact HTTPS public Origin'],
    [
      'plain HTTP origin',
      (c) => ({ ...c, publicOrigin: 'http://synapse.example.test' }),
      'exact HTTPS public Origin',
    ],
    [
      'origin with a path',
      (c) => ({ ...c, publicOrigin: 'https://synapse.example.test/' }),
      'exact HTTPS public Origin',
    ],
    [
      'host not matching',
      (c) => ({ ...c, publicHost: 'other.example.test' }),
      'exact HTTPS public Origin',
    ],
    ['host missing', (c) => ({ ...c, publicHost: undefined }), 'exact HTTPS public Origin'],
    ['build directory missing', (c) => ({ ...c, buildDirectory: '' }), 'build directory required'],
    ['accounts not a list', (c) => ({ ...c, accounts: {} }), 'accounts and hosts required'],
    ['hosts missing', (c) => ({ ...c, hosts: undefined }), 'accounts and hosts required'],
    [
      'account not an object',
      (c) => ({ ...c, accounts: ['alice', c.accounts[1]] }),
      'each gateway account requires',
    ],
    [
      'account hash as a number',
      (c) => ((account(c, 0).passwordHash = 1), c),
      'each gateway account requires',
    ],
    [
      'host not an object',
      (c) => ({ ...c, hosts: [null, c.hosts[1]] }),
      'each private host requires',
    ],
    ['backend as a number', (c) => ((host(c, 0).backend = 1), c), 'each private host requires'],
    [
      'backend token empty',
      (c) => ((host(c, 0).backendToken = ''), c),
      'each private host requires',
    ],
    [
      'backend origin missing',
      (c) => (delete host(c, 1).backendOrigin, c),
      'each private host requires',
    ],
    [
      'fewer hosts than accounts',
      (c) => ({ ...c, hosts: [c.hosts[0]] }),
      'requires an isolated private host',
    ],
    [
      'proxy list not a list',
      (c) => ({ ...c, trustedProxyAddresses: '172.29.103.10' }),
      'array of strings',
    ],
    [
      'proxy address as a number',
      (c) => ({ ...c, trustedProxyAddresses: [1] }),
      'array of strings',
    ],
    ['proxy token as a number', (c) => ({ ...c, proxyToken: 7 }), 'proxy token must be a string'],
    ['user IDs not matching', (c) => ((host(c, 1).userId = 'carol'), c), 'IDs must match exactly'],
    [
      'duplicate account IDs',
      (c) => ((account(c, 1).userId = 'alice'), c),
      'IDs must match exactly',
    ],
    ['backend not a URL', (c) => ((host(c, 0).backend = 'not a url'), c), 'RFC1918 IPv4 backend'],
    [
      'public backend',
      (c) => ((host(c, 0).backend = 'http://203.0.113.5:5174'), c),
      'RFC1918 IPv4 backend',
    ],
    [
      'shared backend token',
      (c) => ((host(c, 1).backendToken = 'token-a'), c),
      'distinct backend endpoints and tokens',
    ],
    [
      'shared backend endpoint',
      (c) => ((host(c, 1).backend = 'http://172.29.101.2:5174'), c),
      'distinct backend endpoints and tokens',
    ],
  ]

  it.each(refusals)('refuses %s with a fixed message', (_name, change, message) => {
    expect(() => validateConfig(change(valid()))).toThrow(message)
  })

  it('never puts a configured secret into a refusal', () => {
    const config = valid()
    host(config, 1).backendToken = 'token-a'
    expect(() => validateConfig(config)).toThrow(/^(?!.*token-a).*$/)
  })

  it('refuses a bad login policy', () => {
    const config = { ...valid(), sessionPolicy: { standard: { idleMs: 0, absoluteMs: 1 } } }
    expect(() => validateConfig(config)).toThrow()
  })
})
