// Runs the end-to-end tests: makes the world they run in, starts the app on it
// with the programs built in this checkout and the scripted runner (which costs
// nothing), runs Playwright and removes the world. `--host node` (the default) or
// `--host rust` chooses the host the page talks to; the rest goes to Playwright.

import { spawnSync } from 'node:child_process'
import { existsSync, mkdtempSync, rmSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { basename, join, resolve } from 'node:path'
import { buildWorld, environmentFor } from '../e2e/world.ts'

const args = process.argv.slice(2)
const hostAt = args.indexOf('--host')
const host = hostAt < 0 ? 'node' : args.splice(hostAt, 2)[1]
if (host !== 'node' && host !== 'rust') {
  console.error('--host is node or rust')
  process.exit(1)
}

const repo = resolve(import.meta.dirname, '..', '..')
const cliBin = join(repo, 'synapse_cli', 'bin')
const pipelineBin = join(repo, 'synapse_pipeline', 'bin')
const binDirs = [cliBin, pipelineBin]
const exe = process.platform === 'win32' ? '.exe' : ''
for (const program of [
  join(cliBin, `synapse${exe}`),
  join(cliBin, `synapse-hook${exe}`),
  join(pipelineBin, `synapse-pipeline${exe}`),
]) {
  if (!existsSync(program)) {
    console.error(`${program} is missing: run \`just build\` first.`)
    process.exit(1)
  }
}

// The world's content root is the checkout's package, whose harness files are a copy.
const assets = spawnSync(process.execPath, [join(repo, 'ci', 'copy-harness-assets.cjs')], {
  stdio: 'inherit',
})
if (assets.status !== 0) process.exit(assets.status ?? 1)

// The wrapper of the harnesses is the app's own, which both hosts find on PATH.
const tauri = join(import.meta.dirname, '..', 'src-tauri')
const build = spawnSync(
  'cargo',
  [
    'build',
    '--manifest-path',
    join(tauri, 'Cargo.toml'),
    '--features',
    'wrap',
    '--bin',
    'synapse-wrap',
    ...(host === 'rust' ? ['--example', 'serve-bus'] : []),
  ],
  { stdio: 'inherit' },
)
if (build.error) console.error(`cargo could not be run: ${build.error.message}`)
if (build.status !== 0) process.exit(build.status ?? 1)
const target = join(tauri, 'target', 'debug')
binDirs.push(target)

// The app is started with the world's home, and builds with `cargo` again: without these it would
// fetch and compile every crate anew.
const env: Record<string, string> = {
  CARGO_HOME: process.env.CARGO_HOME ?? join(homedir(), '.cargo'),
  RUSTUP_HOME: process.env.RUSTUP_HOME ?? join(homedir(), '.rustup'),
}
if (host === 'rust') {
  env.SYNAPSE_DESKTOP_HOST_BIN = join(target, 'examples', `serve-bus${exe}`)
}

// A run's socket path may not pass 100 bytes, so the root is short.
const root = mkdtempSync(join(process.platform === 'win32' ? tmpdir() : '/tmp', 'sd-e2e-'))
if (!basename(root).startsWith('sd-e2e-')) throw new Error('the world is not where it was made')

try {
  const world = buildWorld(root, binDirs)
  const cli = join('node_modules', '@playwright', 'test', 'cli.js')
  const result = spawnSync(process.execPath, [cli, 'test', ...args], {
    stdio: 'inherit',
    env: {
      ...environmentFor(world, binDirs),
      ...env,
      E2E_WORLD: root,
      E2E_HOME: world.home,
      E2E_DATA: world.data,
    },
  })
  process.exitCode = result.status ?? 1
} finally {
  rmSync(root, { recursive: true, force: true })
}
