// Copies what the desktop app brings with it into `src-tauri/resources`, from where Tauri bundles it:
// the native programs, which the harnesses and the app run by their plain names, and the folders with
// the skills and harness files of the two packages. The programs are the ones built in
// this checkout (`just build`); a release builds them for the target and stages them the same way.
// `synapse-open` and `synapse-wrap` belong to the app, so they are built here, with `--release` as a
// release build.

import { spawnSync } from 'node:child_process'
import { chmodSync, cpSync, existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs'
import { join, resolve } from 'node:path'

const repo = resolve(import.meta.dirname, '..', '..')
const out = join(import.meta.dirname, '..', 'src-tauri', 'resources')
const exe = process.platform === 'win32' ? '.exe' : ''
const release = process.argv.includes('--release')
const host = join(import.meta.dirname, '..', 'src-tauri')

const programs = [
  join(repo, 'synapse_cli', 'bin', `synapse${exe}`),
  join(repo, 'synapse_cli', 'bin', `synapse-hook${exe}`),
  join(repo, 'synapse_pipeline', 'bin', `synapse-pipeline${exe}`),
]
for (const program of programs) {
  if (!existsSync(program)) {
    console.error(`${program} is missing: run \`just build\` first.`)
    process.exit(1)
  }
}

const build = spawnSync(
  'cargo',
  [
    'build',
    '--manifest-path',
    join(host, 'Cargo.toml'),
    '--features',
    'open,wrap',
    '--bin',
    'synapse-open',
    '--bin',
    'synapse-wrap',
    ...(release ? ['--release'] : []),
  ],
  { stdio: 'inherit' },
)
if (build.error) console.error(`cargo could not be run: ${build.error.message}`)
if (build.status !== 0) process.exit(build.status ?? 1)
for (const name of ['synapse-open', 'synapse-wrap']) {
  programs.push(join(host, 'target', release ? 'release' : 'debug', `${name}${exe}`))
}

rmSync(out, { recursive: true, force: true })
mkdirSync(join(out, 'bin'), { recursive: true })
for (const program of programs) {
  const target = join(
    out,
    'bin',
    program.slice(program.lastIndexOf(process.platform === 'win32' ? '\\' : '/') + 1),
  )
  cpSync(program, target)
  chmodSync(target, 0o755)
}

// The package's harness files are a copy that is written here, not checked in.
const assets = spawnSync(process.execPath, [join(repo, 'ci', 'copy-harness-assets.cjs')], {
  stdio: 'inherit',
})
if (assets.status !== 0) process.exit(assets.status ?? 1)

// What a package holds that is not its Node launcher: its skills, harness files and templates.
const launcher = new Set(['bin', 'lib', 'platforms', 'package.json'])
for (const name of ['synapse', 'synapse-pipeline']) {
  const from = join(repo, 'packages', name)
  const to = join(out, 'packages', name)
  mkdirSync(to, { recursive: true })
  for (const entry of readdirSync(from)) {
    if (!launcher.has(entry)) cpSync(join(from, entry), join(to, entry), { recursive: true })
  }
}
console.log(`staged in ${out}`)
