// Tests private-host/synapse-harnesses, private-host/synapse-host-start and
// private-host/synapse-gh-install.mjs against a fake seed, a temporary home, a fake
// `npm` and a local release server. No network or Docker is used.
import { execFileSync, spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { createServer, type Server } from 'node:http'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'

const BIN = resolve(import.meta.dirname, '..', 'private-host')
const HARNESSES = resolve(BIN, 'synapse-harnesses')
const HOST_START = resolve(BIN, 'synapse-host-start')

const NPM_HARNESSES = [
  { name: 'claude', pkg: '@anthropic-ai/claude-code', file: 'bin/claude.exe', version: '2.1.347' },
  { name: 'codex', pkg: '@openai/codex', file: 'bin/codex.js', version: '0.177.4' },
  { name: 'opencode', pkg: 'opencode-ai', file: 'bin/opencode.exe', version: '1.19.6' },
]

let root: string
let seed: string
let home: string
let env: NodeJS.ProcessEnv
const servers: Server[] = []

function executable(path: string, content: string) {
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, content)
  chmodSync(path, 0o755)
}

function npmPackage(prefix: string, pkg: string, file: string, name: string, version: string) {
  const dir = join(prefix, 'lib', 'node_modules', pkg)
  executable(join(dir, file), `#!/bin/sh\necho "${name} ${version}"\n`)
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ name: pkg, version }))
  mkdirSync(join(prefix, 'bin'), { recursive: true })
  symlinkSync(`../lib/node_modules/${pkg}/${file}`, join(prefix, 'bin', name))
}

function run(script: string, ...args: string[]) {
  const result = spawnSync('bash', [script, ...args], { env, encoding: 'utf8' })
  return { status: result.status ?? -1, stdout: result.stdout, stderr: result.stderr }
}

function status() {
  const result = run(HARNESSES, 'status', '--json')
  return {
    code: result.status,
    json: JSON.parse(result.stdout) as {
      harnesses: { name: string; state: string; version: string }[]
      warnings: string[]
    },
  }
}

const local = (...parts: string[]) => join(home, '.local', ...parts)

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), 'harnesses-'))
  seed = join(root, 'seed')
  home = join(root, 'home')
  mkdirSync(home)
  for (const h of NPM_HARNESSES) npmPackage(seed, h.pkg, h.file, h.name, h.version)
  executable(join(seed, 'bin', 'gh'), '#!/bin/sh\necho "gh version 2.107.0 (2026-12-10)"\n')
  writeFileSync(
    join(seed, 'versions'),
    'claude 2.1.347\ncodex 0.177.4\nopencode 1.19.6\ngh 2.107.0\n',
  )
  const fakeBin = join(root, 'fake-bin')
  executable(
    join(fakeBin, 'npm'),
    `#!/bin/sh\nprintf '%s|%s\\n' "$NPM_CONFIG_PREFIX" "$*" >> "${join(root, 'npm.log')}"\n`,
  )
  env = {
    PATH: `${fakeBin}:${process.env.PATH ?? ''}`,
    HOME: home,
    SYNAPSE_HARNESS_SEED: seed,
  }
})

afterEach(async () => {
  await Promise.all(
    servers.splice(0).map((server) => new Promise<void>((done) => server.close(() => done()))),
  )
  rmSync(root, { recursive: true, force: true })
})

describe('synapse-harnesses', () => {
  it('seeds every harness into an empty home and reports them as seeded', () => {
    expect(run(HARNESSES, 'status').status).not.toBe(0)
    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    for (const h of NPM_HARNESSES) {
      expect(execFileSync(local('bin', h.name), { encoding: 'utf8' }).trim()).toBe(
        `${h.name} ${h.version}`,
      )
      expect(readlinkSync(local('bin', h.name))).toBe(`../lib/node_modules/${h.pkg}/${h.file}`)
    }
    expect(execFileSync(local('bin', 'gh'), { encoding: 'utf8' })).toContain('2.107.0')
    const { code, json } = status()
    expect(code).toBe(0)
    expect(json.harnesses.map((h) => h.state)).toEqual(['seeded', 'seeded', 'seeded', 'seeded'])
    expect(json.harnesses.map((h) => h.version)).toEqual([
      '2.1.347',
      '0.177.4',
      '1.19.6',
      '2.107.0',
    ])
    expect(json.warnings).toEqual([])
  })

  it('never replaces an installation the user already has', () => {
    npmPackage(join(home, '.local'), '@openai/codex', 'bin/codex.js', 'codex', '0.200.0')
    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    expect(execFileSync(local('bin', 'codex'), { encoding: 'utf8' }).trim()).toBe('codex 0.200.0')
    const codex = status().json.harnesses.find((h) => h.name === 'codex')
    expect(codex).toMatchObject({ state: 'user', version: '0.200.0' })
  })

  it('reports a harness installed outside npm as installed by the user, and every other harness too', () => {
    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    // Claude Code's own installer puts its program in ~/.local/bin, with no npm package.
    rmSync(local('bin', 'claude'))
    rmSync(local('lib', 'node_modules', '@anthropic-ai', 'claude-code'), { recursive: true })
    executable(local('bin', 'claude'), '#!/bin/sh\necho native\n')
    const { code, json } = status()
    expect(code).toBe(0)
    expect(json.harnesses.map((h) => h.name).sort()).toEqual(['claude', 'codex', 'gh', 'opencode'])
    expect(json.harnesses.find((h) => h.name === 'claude')).toMatchObject({
      state: 'user',
      version: '',
    })
  })

  it('reports missing and broken harnesses and programs that hide image programs', () => {
    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    rmSync(local('bin', 'opencode'))
    rmSync(local('lib', 'node_modules', '@openai', 'codex'), { recursive: true })
    executable(local('bin', 'ls'), '#!/bin/sh\n')
    const { code, json } = status()
    expect(code).not.toBe(0)
    expect(json.harnesses.find((h) => h.name === 'opencode')?.state).toBe('missing')
    expect(json.harnesses.find((h) => h.name === 'codex')?.state).toBe('broken')
    expect(json.warnings.some((w) => w.includes('.local/bin/ls hides'))).toBe(true)
  })

  it('reseeds a broken harness from the image copy', () => {
    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    rmSync(local('lib', 'node_modules', '@openai', 'codex'), { recursive: true })
    expect(run(HARNESSES, 'reseed', 'codex').status).toBe(0)
    expect(execFileSync(local('bin', 'codex'), { encoding: 'utf8' }).trim()).toBe('codex 0.177.4')
    expect(run(HARNESSES, 'reseed', 'everything').status).toBe(2)
  })

  it('updates npm harnesses into the home with npm', () => {
    expect(run(HARNESSES, 'update', 'codex').status).toBe(0)
    expect(run(HARNESSES, 'update', 'nonsense').status).toBe(2)
    const log = readFileSync(join(root, 'npm.log'), 'utf8').trim().split('\n')
    expect(log).toEqual([`${local()}|install -g --no-fund --no-audit @openai/codex@latest`])
  })

  it('updates gh from a release archive only when its checksum matches', async () => {
    const version = '2.200.0'
    const work = join(root, 'release')
    const dir = join(work, `gh_${version}_linux_amd64`, 'bin')
    executable(join(dir, 'gh'), `#!/bin/sh\necho "gh version ${version} (2027-01-01)"\n`)
    const archiveName = `gh_${version}_linux_amd64.tar.gz`
    execFileSync('tar', ['-czf', join(work, archiveName), '-C', work, `gh_${version}_linux_amd64`])
    const archive = readFileSync(join(work, archiveName))
    let digest = createHash('sha256').update(archive).digest('hex')
    const server = createServer((request, response) => {
      if (request.url === '/latest') {
        const base = `http://127.0.0.1:${(server.address() as { port: number }).port}`
        response.end(
          JSON.stringify({
            tag_name: `v${version}`,
            assets: [
              { name: archiveName, browser_download_url: `${base}/archive` },
              { name: `gh_${version}_checksums.txt`, browser_download_url: `${base}/sums` },
            ],
          }),
        )
      } else if (request.url === '/archive') response.end(archive)
      else if (request.url === '/sums') response.end(`${digest}  ${archiveName}\n`)
      else response.writeHead(404).end()
    })
    servers.push(server)
    await new Promise<void>((done) => server.listen(0, '127.0.0.1', done))
    const port = (server.address() as { port: number }).port
    env.SYNAPSE_GH_RELEASES_URL = `http://127.0.0.1:${port}/latest`
    const runAsync = () =>
      new Promise<number>((done) => {
        const child = spawn('bash', [HARNESSES, 'update', 'gh'], { env, stdio: 'ignore' })
        child.on('exit', (code) => done(code ?? -1))
      })
    if (process.arch !== 'x64') return

    expect(run(HARNESSES, 'seed-missing').status).toBe(0)
    digest = '0'.repeat(64)
    expect(await runAsync()).not.toBe(0)
    expect(execFileSync(local('bin', 'gh'), { encoding: 'utf8' })).toContain('2.107.0')

    digest = createHash('sha256').update(archive).digest('hex')
    expect(await runAsync()).toBe(0)
    expect(execFileSync(local('bin', 'gh'), { encoding: 'utf8' })).toContain(version)
    expect(status().json.harnesses.find((h) => h.name === 'gh')).toMatchObject({
      state: 'user',
      version,
    })
  })
})

describe('synapse-host-start', () => {
  it('seeds missing harnesses, logs, and starts the host command', () => {
    const result = run(HOST_START, 'sh', '-c', 'echo host-started')
    expect(result.status).toBe(0)
    expect(result.stdout.trim()).toBe('host-started')
    expect(existsSync(local('bin', 'claude'))).toBe(true)
    expect(readFileSync(local('state', 'synapse-harnesses.log'), 'utf8')).toContain('seeded claude')
  })

  it('still starts the host when seeding fails', () => {
    env.SYNAPSE_HARNESS_SEED = join(root, 'no-seed-here')
    const result = run(HOST_START, 'sh', '-c', 'echo host-started')
    expect(result.status).toBe(0)
    expect(result.stdout.trim()).toBe('host-started')
    expect(result.stderr).toContain('seeding incomplete')
    expect(readFileSync(local('state', 'synapse-harnesses.log'), 'utf8')).toContain(
      'could not seed',
    )
  })
})
