// Tests scripts/live-deploy.sh against a real Git checkout and fake `docker`
// and `curl` programs. No Docker daemon, VPS or network is used.
import { execFileSync, spawnSync } from 'node:child_process'
import {
  chmodSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir, userInfo } from 'node:os'
import { join, resolve } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'

const SCRIPT = resolve(import.meta.dirname, 'live-deploy.sh')
const DESKTOP = resolve(import.meta.dirname, '..')
// The Synapse version the image pins; the fake images report it, as real ones built from it would.
const SYNAPSE_VERSION =
  /@imunitic\/synapse@([0-9][0-9.]*)/.exec(
    readFileSync(join(DESKTOP, 'Dockerfile.private-host'), 'utf8'),
  )?.[1] ?? 'missing'
const SECRET = 'live-token-must-never-appear-0123456789'

// The fake Docker keeps its state in a JSON file and logs every call.
const FAKE_DOCKER = String.raw`#!/usr/bin/env node
const fs = require('node:fs')
const zlib = require('node:zlib')
const file = process.env.FAKE_DOCKER_STATE
const s = JSON.parse(fs.readFileSync(file, 'utf8'))
const args = process.argv.slice(2)
s.log.push(args.join(' '))
const save = () => fs.writeFileSync(file, JSON.stringify(s, null, 1))
const out = (text) => process.stdout.write(text + '\n')
const fail = (code = 1) => { save(); process.exit(code) }
const tag = process.env.SYNAPSE_RELEASE || 'dev'
const services = ['gateway', 'backend_a', 'backend_b']
const limits = {
  gateway: ['268435456', '64', 'false'],
  backend_a: ['3221225472', '512', 'true'],
  backend_b: ['2147483648', '256', 'true'],
}
const byId = (id) => s.containers.find((c) => c.id === id)
const project = () => s.containers.filter((c) => c.project === 'synapse_desktop')

function compose(rest) {
  let i = 0
  while (i < rest.length && rest[i].startsWith('-')) i += rest[i] === '-d' ? 1 : 2
  const sub = rest[i]
  const tail = rest.slice(i + 1)
  const svc = tail.filter((a) => !a.startsWith('-')).pop()
  if (sub === 'ps') {
    const c = project().find((c) => c.service === svc)
    if (c && (tail.includes('-a') || c.state === 'running')) out(c.id)
    return
  }
  if (sub === 'build') {
    if (s.failBuild) fail()
    for (const name of services) s.images['synapse-live/' + name + ':' + tag] = { id: 'img-' + tag + '-' + name, version: s.buildVersion, harnesses: true }
    return
  }
  if (sub === 'stop') { for (const c of project()) c.state = 'exited'; return }
  if (sub === 'start') { for (const c of project()) c.state = 'running'; return }
  if (sub === 'up') {
    s.containers = s.containers.filter((c) => c.project !== 'synapse_desktop')
    for (const name of services) {
      const image = 'synapse-live/' + name + ':' + tag
      if (!s.images[image]) fail()
      s.counter++
      s.containers.push({
        id: 'c' + s.counter, service: name, project: 'synapse_desktop', image,
        imageId: s.images[image].id, state: 'running',
        health: (s.unhealthy || []).includes(tag) ? 'unhealthy' : 'healthy',
        limits: limits[name],
        mounts: name === 'gateway' ? '' : 'synapse_desktop_home_' + name.slice(-1) + ':/home/node ',
      })
    }
    return
  }
  if (sub === 'exec') {
    const c = project().find((c) => c.service === tail[1])
    if (!c || c.state !== 'running') fail()
    if (tail.includes('--version')) { out('synapse ' + (c.version || s.images[c.image].version)); return }
    const harnesses = !c.version && s.images[c.image] && s.images[c.image].harnesses
    if (tail.includes('command -v synapse-harnesses')) { if (!harnesses) fail(); return }
    if (tail.includes('synapse-harnesses')) { if (!harnesses || (s.missingHarness || []).includes(c.service)) fail(); out('{}'); return }
    out('    1     0 docker-init     /sbin/docker-init -- node server/index.ts')
    out('    7     1 node            node server/index.ts')
    for (const line of s.processes[c.service] || []) out(line)
    return
  }
  fail(3)
}

const [cmd, ...rest] = args
if (cmd === 'info') out('["name=seccomp,profile=builtin","name=rootless"]')
else if (cmd === 'compose') compose(rest)
else if (cmd === 'inspect') {
  const format = rest[1]
  const c = byId(rest[2])
  if (!c) fail()
  if (format.includes('State.Status')) out(c.state + ' ' + c.health + ' 0')
  else if (format.includes('Config.Image')) out(c.image)
  else if (format.includes('HostConfig.Memory')) out(c.limits.join(' '))
  else if (format.includes('Mounts')) out(c.mounts)
  else if (format === '{{.Image}}') out(c.imageId)
  else if (format.includes('State.ExitCode')) out(c.state === 'running' ? '0 false' : '1 false')
  else if (format.includes('State.Error')) out('')
  else if (format.includes('Health.Log')) out('connect ECONNREFUSED')
  else fail(3)
} else if (cmd === 'image' && rest[0] === 'inspect') {
  const names = rest.slice(1).filter((a, i, all) => a !== '-f' && all[i - 1] !== '-f')
  if (!names.every((name) => s.images[name])) fail()
  if (rest.includes('-f')) for (const name of names) out(s.images[name].id)
} else if (cmd === 'image' && rest[0] === 'rm') {
  delete s.images[rest[1]]
} else if (cmd === 'tag') {
  const c = s.containers.find((c) => c.imageId === rest[0])
  s.images[rest[1]] = { id: rest[0], version: c ? c.version : s.buildVersion }
} else if (cmd === 'volume' && rest[0] === 'inspect') {
  if (!rest.slice(1).every((v) => s.volumes.includes(v))) fail()
} else if (cmd === 'run') {
  const image = rest.find((a) => a.startsWith('synapse-live/'))
  if (!s.images[image]) fail()
  if (rest.includes('--version')) out('synapse ' + s.images[image].version)
  else {
    if (s.failBackup) fail()
    const to = rest[rest.indexOf('-v', rest.indexOf('-v') + 1) + 1].split(':')[0]
    const target = rest[rest.indexOf('-czf') + 1].replace('/to/', '')
    fs.writeFileSync(to + '/' + target, zlib.gzipSync('home'))
  }
} else if (cmd === 'logs') {
  const c = byId(rest[rest.length - 1])
  if (!c) fail()
  out(c.service + ' output line')
} else if (cmd === 'ps') {
  for (const c of s.containers) out(c.id + ' ' + c.service + ' ' + c.state + ' ' + (c.project || ''))
} else fail(3)
save()
`

const FAKE_CURL = `#!/usr/bin/env bash
[[ -f "$FAKE_DOCKER_STATE.healthz-down" ]] && exit 7
printf '{"status":"ok"}'
`

interface Run {
  readonly status: number
  readonly stdout: string
  readonly stderr: string
}

let root: string
let repo: string
let origin: string
let env: NodeJS.ProcessEnv
let commits: string[]

const git = (cwd: string, ...args: string[]) =>
  execFileSync('git', args, { cwd, encoding: 'utf8' }).trim()

function state(): Record<string, unknown> & {
  containers: { service: string; image: string; state: string }[]
  images: Record<string, unknown>
  log: string[]
} {
  return JSON.parse(readFileSync(join(root, 'docker.json'), 'utf8'))
}

function patchState(change: Record<string, unknown>) {
  writeFileSync(join(root, 'docker.json'), JSON.stringify({ ...state(), ...change }))
}

function run(...args: string[]): Run {
  const result = spawnSync('bash', [SCRIPT, ...args], { env, encoding: 'utf8' })
  return { status: result.status ?? -1, stdout: result.stdout, stderr: result.stderr }
}

function lastReport(): Record<string, unknown> & {
  outcome: string
  checks: { ok: boolean }[]
  failures: Record<string, string>[]
} {
  const reports = join(root, 'state', 'reports')
  const files = readdirSync(reports).sort()
  const text = readFileSync(join(reports, files[files.length - 1] ?? ''), 'utf8')
  expect(text).not.toContain(SECRET)
  return JSON.parse(text)
}

function commit(message: string) {
  writeFileSync(join(origin, 'release.txt'), message)
  mkdirSync(join(origin, 'synapse_desktop', 'private-host'), { recursive: true })
  const start = join(origin, 'synapse_desktop', 'private-host', 'start')
  writeFileSync(start, `#!/bin/sh\n# ${message}\n`)
  chmodSync(start, 0o755)
  git(origin, 'add', '-A')
  git(origin, 'commit', '-q', '-m', message)
  commits.push(git(origin, 'rev-parse', 'HEAD'))
}

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), 'live-deploy-'))
  origin = join(root, 'origin')
  repo = join(root, 'repo')
  commits = []
  mkdirSync(join(origin, 'synapse_desktop'), { recursive: true })
  for (const name of ['compose.private-staging.yml', 'Dockerfile.private-host']) {
    copyFileSync(join(DESKTOP, name), join(origin, 'synapse_desktop', name))
  }
  git(origin, 'init', '-q', '-b', 'main')
  git(origin, 'config', 'user.email', 'test@example.test')
  git(origin, 'config', 'user.name', 'test')
  commit('first')
  git(root, 'clone', '-q', origin, repo)
  git(repo, 'checkout', '-q', '--detach', commits[0] ?? '')
  writeFileSync(join(repo, '.git', 'info', 'exclude'), '.env.live\n')
  writeFileSync(join(repo, '.env.live'), `SYNAPSE_BACKEND_A_TOKEN=${SECRET}\n`)
  chmodSync(join(repo, '.env.live'), 0o600)
  for (const n of [2, 3, 4, 5]) commit(`release ${n}`)

  const bin = join(root, 'bin')
  mkdirSync(bin)
  writeFileSync(join(bin, 'docker'), FAKE_DOCKER)
  writeFileSync(join(bin, 'curl'), FAKE_CURL)
  chmodSync(join(bin, 'docker'), 0o755)
  chmodSync(join(bin, 'curl'), 0o755)

  // The live containers as started by hand, before the first adopt.
  const live = (service: string, n: number) => ({
    id: `live${n}`,
    service,
    project: 'synapse_desktop',
    image: `synapse_desktop-${service}`,
    imageId: `img-live-${service}`,
    version: SYNAPSE_VERSION,
    state: 'running',
    health: 'none',
    limits: {
      gateway: ['268435456', '64', 'false'],
      backend_a: ['3221225472', '512', 'true'],
      backend_b: ['2147483648', '256', 'true'],
    }[service],
    mounts: service === 'gateway' ? '' : `synapse_desktop_home_${service.slice(-1)}:/home/node `,
  })
  writeFileSync(
    join(root, 'docker.json'),
    JSON.stringify({
      containers: [
        live('gateway', 1),
        live('backend_a', 2),
        live('backend_b', 3),
        { id: 'rb1', service: 'readback', project: 'readback', state: 'running' },
        { id: 'cd1', service: 'caddy', project: '', state: 'running' },
      ],
      images: {},
      volumes: ['synapse_desktop_home_a', 'synapse_desktop_home_b'],
      processes: {},
      buildVersion: SYNAPSE_VERSION,
      counter: 10,
      log: [],
    }),
  )
  env = {
    PATH: `${bin}:${process.env.PATH ?? ''}`,
    HOME: root,
    FAKE_DOCKER_STATE: join(root, 'docker.json'),
    SYNAPSE_LIVE_REPO: repo,
    SYNAPSE_LIVE_STATE: join(root, 'state'),
    SYNAPSE_LIVE_BACKUPS: join(root, 'backups'),
    SYNAPSE_LIVE_USER: userInfo().username,
    SYNAPSE_LIVE_HEALTH_TIMEOUT: '1',
    SYNAPSE_LIVE_POLL_SECONDS: '0',
    SYNAPSE_LIVE_MIN_FREE_KB: '1',
  }
})

afterEach(() => {
  rmSync(root, { recursive: true, force: true })
})

function expectNoDestructiveCalls() {
  for (const call of state().log) {
    expect(call).not.toMatch(/\bdown\b|\bprune\b|volume rm|\bconfig\b(?! --quiet)/)
  }
}

describe('live-deploy.sh', { timeout: 120_000 }, () => {
  it('refuses to run as another user or outside rootless Docker', () => {
    env.SYNAPSE_LIVE_USER = 'synapse-deploy-other'
    expect(run('status').status).not.toBe(0)
    env.SYNAPSE_LIVE_USER = userInfo().username
    writeFileSync(join(root, 'bin', 'docker'), '#!/usr/bin/env bash\necho "[]"\n')
    const result = run('deploy', commits[1] ?? '')
    expect(result.status).not.toBe(0)
    expect(result.stderr).toContain('rootless')
  })

  it('refuses to deploy before adopt, and adopt only once', () => {
    const before = run('deploy', commits[1] ?? '')
    expect(before.status).not.toBe(0)
    expect(lastReport().outcome).toBe('failed-unchanged')
    expect(run('adopt').status).toBe(0)
    expect(state().images[`synapse-live/backend_a:${commits[0]?.slice(0, 12)}`]).toBeDefined()
    expect(run('adopt').status).not.toBe(0)
  })

  it('checks out readable source files although the run uses umask 077', () => {
    // An earlier owner-only checkout, as the first live deploys left it.
    chmodSync(join(repo, 'release.txt'), 0o600)
    expect(run('adopt').status).toBe(0)
    expect(run('deploy', commits[1] ?? '').status).toBe(0)
    const mode = (path: string) => statSync(join(repo, path)).mode & 0o777
    expect(mode('release.txt')).toBe(0o644)
    expect(mode('synapse_desktop/private-host/start')).toBe(0o755)
    expect(mode('synapse_desktop/private-host')).toBe(0o755)
    expect(mode('synapse_desktop/compose.private-staging.yml')).toBe(0o644)
    // Untracked secrets keep their own mode.
    expect(mode('.env.live')).toBe(0o600)
  })

  it('deploys, backs up both homes, verifies and records the release', () => {
    expect(run('adopt').status).toBe(0)
    patchState({
      processes: {
        backend_a: [
          '   20     7 bash            bash -l',
          '   21    20 claude          claude --secret-prompt',
        ],
      },
    })
    const result = run('deploy', commits[1] ?? '')
    expect(result.status, result.stderr).toBe(0)
    expect(result.stdout + result.stderr).not.toContain(SECRET)
    const report = lastReport()
    expect(report.outcome).toBe('deployed')
    expect(report.release_before).toBe(commits[0])
    expect(report.release_after).toBe(commits[1])
    expect(report.checks.every((c) => c.ok)).toBe(true)
    expect(JSON.stringify(report.terminals)).toContain('"terminals":"1"')
    expect(JSON.stringify(report.terminals)).toContain('"claude"')
    expect(JSON.stringify(report)).not.toContain('secret-prompt')
    expect(readFileSync(join(root, 'state', 'current'), 'utf8').trim()).toBe(commits[1])
    expect(readFileSync(join(root, 'state', 'previous'), 'utf8').trim()).toBe(commits[0])
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[1])
    const backups = readdirSync(join(root, 'backups'))
    expect(backups).toHaveLength(1)
    const dir = join(root, 'backups', backups[0] ?? '')
    expect(statSync(dir).mode & 0o777).toBe(0o700)
    for (const home of ['home_a.tgz', 'home_b.tgz']) {
      expect(statSync(join(dir, home)).mode & 0o777).toBe(0o600)
    }
    const tag = commits[1]?.slice(0, 12)
    expect(
      state().containers.filter((c) => c.image === `synapse-live/gateway:${tag}`),
    ).toHaveLength(1)
    expect(state().containers.find((c) => c.service === 'readback')?.state).toBe('running')
    expectNoDestructiveCalls()
  })

  it('leaves the live release untouched when the build fails', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ failBuild: true })
    expect(run('deploy', commits[1] ?? '').status).not.toBe(0)
    expect(lastReport().outcome).toBe('failed-unchanged')
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[0])
    expect(state().containers.filter((c) => c.state === 'running')).toHaveLength(5)
    expect(state().log.some((call) => call.includes(' stop'))).toBe(false)
  })

  it('refuses an image with another Synapse version than the Dockerfile pins', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ buildVersion: '0.39.0' })
    expect(run('deploy', commits[1] ?? '').status).not.toBe(0)
    expect(lastReport().outcome).toBe('failed-unchanged')
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[0])
  })

  it('starts the old release again when a backup fails', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ failBackup: true })
    const failed = run('deploy', commits[1] ?? '')
    expect(failed.status).not.toBe(0)
    expect(lastReport().outcome).toBe('failed-unchanged')
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[0])
    expect(readdirSync(join(root, 'backups'))).toHaveLength(0)
    const project = state().containers.filter((c) => c.image?.startsWith('synapse_desktop-'))
    expect(project.map((c) => c.state)).toEqual(['running', 'running', 'running'])
  })

  it('rolls back by itself when the new release fails verification', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ unhealthy: [commits[1]?.slice(0, 12)] })
    const result = run('deploy', commits[1] ?? '')
    expect(result.status).not.toBe(0)
    const report = lastReport()
    expect(report.outcome).toBe('rolled-back')
    expect(report.release_after).toBe(commits[0])
    expect(report.checks.some((c) => !c.ok)).toBe(true)
    // Why each service failed is kept, though the rollback replaces its container.
    expect(report.failures.map((f) => f.service)).toEqual(['gateway', 'backend_a', 'backend_b'])
    expect(report.failures[0]).toMatchObject({
      exit_code: '0',
      oom_killed: 'false',
      healthcheck: 'connect ECONNREFUSED',
      output: 'gateway output line',
    })
    expect(result.stderr).toContain('gateway| gateway output line')
    expect(readFileSync(join(root, 'state', 'current'), 'utf8').trim()).toBe(commits[0])
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[0])
    const tag = commits[0]?.slice(0, 12)
    expect(
      state().containers.filter((c) => c.image === `synapse-live/backend_a:${tag}`),
    ).toHaveLength(1)
    expectNoDestructiveCalls()
  })

  it('rolls back when a backend of the new release misses a harness', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ missingHarness: ['backend_b'] })
    expect(run('deploy', commits[1] ?? '').status).not.toBe(0)
    const report = lastReport()
    expect(report.outcome).toBe('rolled-back')
    expect(JSON.stringify(report.checks)).toContain('backend_b harnesses present')
    // The adopted release predates synapse-harnesses, so its check is skipped.
    expect(report.checks.filter((c) => !c.ok)).toHaveLength(1)
  })

  it('reports rollback-failed when the old release fails too', () => {
    expect(run('adopt').status).toBe(0)
    patchState({ unhealthy: [commits[0]?.slice(0, 12), commits[1]?.slice(0, 12)] })
    expect(run('deploy', commits[1] ?? '').status).not.toBe(0)
    expect(lastReport().outcome).toBe('rollback-failed')
  })

  it('rolls back on request to the previous or a named kept release', () => {
    expect(run('adopt').status).toBe(0)
    expect(run('deploy', commits[1] ?? '').status).toBe(0)
    expect(run('deploy', commits[2] ?? '').status).toBe(0)
    const back = run('rollback')
    expect(back.status, back.stderr).toBe(0)
    expect(lastReport().outcome).toBe('rolled-back')
    expect(readFileSync(join(root, 'state', 'current'), 'utf8').trim()).toBe(commits[1])
    expect(run('rollback', commits[0]?.slice(0, 12) ?? '').status).toBe(0)
    expect(readFileSync(join(root, 'state', 'current'), 'utf8').trim()).toBe(commits[0])
    expect(git(repo, 'rev-parse', 'HEAD')).toBe(commits[0])
    expect(run('rollback', 'feedfacecafe').status).not.toBe(0)
  })

  it('allows one run at a time', () => {
    expect(run('adopt').status).toBe(0)
    const holder = spawnSync(
      'bash',
      [
        '-c',
        `exec 9>"$1"; flock 9; bash "$2" deploy "$3"; exit $?`,
        'x',
        join(root, 'state', 'lock'),
        SCRIPT,
        commits[1] ?? '',
      ],
      { env, encoding: 'utf8' },
    )
    expect(holder.status).not.toBe(0)
    expect(holder.stderr).toContain('another live-deploy run is in progress')
  })

  it('keeps images of 3 releases and 5 backups', () => {
    expect(run('adopt').status).toBe(0)
    for (const n of [1, 2, 3, 4]) {
      expect(run('deploy', commits[n] ?? '').status).toBe(0)
    }
    for (const n of [1, 2, 3, 4, 5, 6]) {
      mkdirSync(join(root, 'backups', `2026010${n}T000000Z-aaaaaaaaaaaa`))
    }
    writeFileSync(join(root, 'backups', 'keep-me-unrelated'), 'x')
    expect(run('rollback').status).toBe(0)
    expect(run('deploy', commits[4] ?? '').status).toBe(0)
    const images = Object.keys(state().images)
    for (const n of [0, 1]) {
      expect(images.some((i) => i.endsWith(commits[n]?.slice(0, 12) ?? '-'))).toBe(false)
    }
    for (const n of [2, 3, 4]) {
      expect(images.filter((i) => i.endsWith(commits[n]?.slice(0, 12) ?? '-'))).toHaveLength(3)
    }
    const backups = readdirSync(join(root, 'backups'))
    expect(backups.filter((b) => b !== 'keep-me-unrelated')).toHaveLength(5)
    expect(backups).toContain('keep-me-unrelated')
    expectNoDestructiveCalls()
  })

  it('reports status as JSON for the update page', () => {
    expect(run('adopt').status).toBe(0)
    expect(run('deploy', commits[1] ?? '').status).toBe(0)
    const result = run('status', '--json')
    expect(result.status).toBe(0)
    expect(result.stdout).not.toContain(SECRET)
    const status = JSON.parse(result.stdout)
    expect(status.current).toBe(commits[1])
    expect(status.previous).toBe(commits[0])
    expect(status.services).toHaveLength(3)
    expect(status.releases.map((r: { commit: string }) => r.commit)).toEqual([
      commits[0],
      commits[1],
    ])
    expect(status.backups).toHaveLength(1)
    expect(status.last_run.outcome).toBe('deployed')
    expect(existsSync(join(root, 'state', 'last-report'))).toBe(true)
  })
})
