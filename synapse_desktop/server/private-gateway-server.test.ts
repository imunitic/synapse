// Process-level smoke test for the actual opt-in gateway executable.
// Synthetic accounts and a disposable Vite fixture; no VPS or external listener.
import { spawn, type ChildProcess } from 'node:child_process'
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { hashGatewayPassword } from './gateway-password-verifier.ts'
import { stopChild } from './gateway-test-waits.ts'

const children: ChildProcess[] = []
const directories: string[] = []

async function freePort(): Promise<number> {
  const server = createServer()
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  if (!address || typeof address === 'string') throw new Error('invalid test address')
  const port = address.port
  await new Promise<void>((resolve) => server.close(() => resolve()))
  return port
}

afterEach(async () => {
  // Each gateway process is seen to exit, so none outlives its test.
  await Promise.all(children.splice(0).map((child) => stopChild(child)))
  await Promise.all(directories.splice(0).map((path) => rm(path, { recursive: true, force: true })))
})

describe('private gateway executable', () => {
  it('rejects dedicated ingress without a trusted proxy before loading assets', async () => {
    const root = await mkdtemp(join(tmpdir(), 'synapse-gateway-ingress-'))
    directories.push(root)
    const configPath = join(root, 'gateway.json')
    await writeFile(
      configPath,
      JSON.stringify({
        port: 5180,
        publicHost: 'staging.example.test',
        publicOrigin: 'https://staging.example.test',
        buildDirectory: root,
        accounts: [],
        hosts: [],
      }),
    )
    const child = spawn(process.execPath, ['server/private-gateway-server.ts'], {
      cwd: join(import.meta.dirname, '..'),
      env: {
        ...process.env,
        SYNAPSE_PRIVATE_GATEWAY_CONFIG: configPath,
        SYNAPSE_PRIVATE_GATEWAY_CONTAINER_BIND: '1',
        SYNAPSE_PRIVATE_GATEWAY_BIND_ADDRESS: '172.29.103.2',
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    children.push(child)
    let output = ''
    child.stdout?.on('data', (chunk: Buffer) => {
      output += chunk.toString()
    })
    child.stderr?.on('data', (chunk: Buffer) => {
      output += chunk.toString()
    })
    const code = await new Promise<number | null>((resolve, reject) => {
      child.once('error', reject)
      child.once('close', resolve)
    })
    expect(code).toBe(1)
    expect(output).toContain(
      'private gateway requires valid trusted proxy IPs for dedicated ingress',
    )
    expect(output).not.toContain('listening')
  })

  // Starts the gateway with `text` as its config file and returns its exit code and output.
  async function startWith(text: string) {
    const root = await mkdtemp(join(tmpdir(), 'synapse-gateway-startup-'))
    directories.push(root)
    const configPath = join(root, 'gateway.json')
    await writeFile(configPath, text)
    const child = spawn(process.execPath, ['server/private-gateway-server.ts'], {
      cwd: join(import.meta.dirname, '..'),
      env: { ...process.env, SYNAPSE_PRIVATE_GATEWAY_CONFIG: configPath },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    children.push(child)
    let output = ''
    child.stdout?.on('data', (chunk: Buffer) => (output += chunk.toString()))
    child.stderr?.on('data', (chunk: Buffer) => (output += chunk.toString()))
    const code = await new Promise<number | null>((resolve, reject) => {
      child.once('error', reject)
      child.once('close', resolve)
    })
    return { code, output }
  }

  it('says which configuration rule failed', async () => {
    const { code, output } = await startWith(
      JSON.stringify({
        port: 5180,
        publicHost: 'staging.example.test',
        publicOrigin: 'http://staging.example.test',
        buildDirectory: '/nowhere',
        accounts: [],
        hosts: [],
      }),
    )
    expect(code).toBe(1)
    expect(output.trim()).toBe(
      'private gateway startup failed: invalid gateway config: private gateway requires an exact HTTPS public Origin',
    )
  })

  it('does not print the config when it is not valid JSON', async () => {
    const { code, output } = await startWith('{"backendToken": "fixture-secret-token",')
    expect(code).toBe(1)
    expect(output.trim()).toBe(
      'private gateway startup failed: the gateway config file is not valid JSON',
    )
  })

  it('serves protected assets only after authenticating with fixture credentials', async () => {
    const root = await mkdtemp(join(tmpdir(), 'synapse-gateway-process-'))
    directories.push(root)
    const dist = join(root, 'dist')
    await mkdir(join(dist, '.vite'), { recursive: true })
    await mkdir(join(dist, 'assets'), { recursive: true })
    await writeFile(
      join(dist, '.vite', 'manifest.json'),
      JSON.stringify({ 'index.html': { file: 'assets/main.js' } }),
    )
    await writeFile(
      join(dist, 'index.html'),
      '<html><script src="/assets/main.js"></script></html>',
    )
    await writeFile(join(dist, 'assets', 'main.js'), 'console.log("fixture")')
    const port = await freePort()
    const backendPort = await freePort()
    const publicHost = `127.0.0.1:${port}`
    const origin = `https://${publicHost}`
    const configPath = join(root, 'gateway.json')
    await writeFile(
      configPath,
      JSON.stringify({
        port,
        publicHost,
        publicOrigin: origin,
        buildDirectory: dist,
        accounts: [
          {
            username: 'fixture',
            userId: 'fixture',
            passwordHash: await hashGatewayPassword('fixture-password-long'),
          },
        ],
        hosts: [
          {
            userId: 'fixture',
            backend: `http://127.0.0.1:${backendPort}`,
            backendToken: 'fixture-backend-token',
            backendOrigin: 'http://gateway.internal',
          },
        ],
      }),
    )
    const child = spawn(process.execPath, ['server/private-gateway-server.ts'], {
      cwd: join(import.meta.dirname, '..'),
      env: { ...process.env, SYNAPSE_PRIVATE_GATEWAY_CONFIG: configPath },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    children.push(child)
    let output = ''
    child.stdout?.on('data', (chunk: Buffer) => {
      output += chunk.toString()
    })
    child.stderr?.on('data', (chunk: Buffer) => {
      output += chunk.toString()
    })
    let lastStatus = 0
    const url = `http://127.0.0.1:${port}`
    let ready = false
    for (let attempt = 0; attempt < 100; attempt++) {
      if (child.exitCode !== null) throw new Error('private gateway exited before becoming ready')
      try {
        const response = await fetch(`${url}/login`, {})
        lastStatus = response.status
        if (response.status === 200) {
          ready = true
          break
        }
      } catch {
        /* listener not yet ready */
      }
      await new Promise((resolve) => setTimeout(resolve, 50))
    }
    expect(ready, `gateway readiness failed: HTTP ${lastStatus}; child output: ${output}`).toBe(
      true,
    )
    expect((await fetch(url, {})).status).toBe(401)
    expect((await fetch(`${url}/assets/main.js`, {})).status).toBe(401)
    const login = await fetch(`${url}/auth/session`, {
      method: 'POST',
      headers: { Origin: origin, 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: 'fixture', password: 'fixture-password-long' }),
    })
    expect(login.status).toBe(200)
    const cookie = login.headers.get('set-cookie')?.split(';')[0]
    expect(cookie).toBeTruthy()
    expect((await fetch(url, { headers: { Cookie: cookie ?? '' } })).status).toBe(200)
    expect(
      (
        await fetch(`${url}/assets/main.js`, {
          headers: { Cookie: cookie ?? '' },
        })
      ).status,
    ).toBe(200)
    // docker stop sends SIGTERM; the gateway, PID 1 in its container, must leave
    // by itself well before the 10 s kill instead of ignoring it.
    const started = Date.now()
    const stopped = new Promise<number | null>((resolve) => child.once('close', resolve))
    child.kill('SIGTERM')
    expect(await stopped).toBe(0)
    expect(Date.now() - started).toBeLessThan(5000)
    expect(output).toContain('private gateway stopping on SIGTERM')
  }, 20_000)
})
