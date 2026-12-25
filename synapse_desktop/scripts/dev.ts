// Starts the host and the Vite dev server with one per-launch token. The
// server restarts itself when one of its files changes, keeping the token. With
// SYNAPSE_DESKTOP_HOST_BIN set, the server is that program (the Rust host) and
// does not restart itself. The host finds `synapse-wrap`, built here with
// `cargo`, on its PATH.

import { spawn, spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { delimiter, join } from 'node:path'

const env: NodeJS.ProcessEnv = {
  ...process.env,
  SYNAPSE_DESKTOP_TOKEN: randomBytes(24).toString('hex'),
}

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
  ],
  { stdio: 'inherit' },
)
if (build.error) console.error(`cargo could not be run: ${build.error.message}`)
if (build.status !== 0) process.exit(build.status ?? 1)
// Windows spells it `Path`, and a second spelling would be a second variable.
const pathName = Object.keys(env).find((name) => name.toUpperCase() === 'PATH') ?? 'PATH'
env[pathName] = [join(tauri, 'target', 'debug'), env[pathName]].filter(Boolean).join(delimiter)

const hostBin = process.env.SYNAPSE_DESKTOP_HOST_BIN
const children = [
  hostBin
    ? spawn(hostBin, [], { env, stdio: 'inherit' })
    : spawn(process.execPath, ['--watch', 'server/index.ts'], { env, stdio: 'inherit' }),
  spawn(process.execPath, ['node_modules/vite/bin/vite.js'], { env, stdio: 'inherit' }),
]

function stopAll(): void {
  for (const child of children) child.kill()
}

// Either one ending ends the other; the exit code is the first one's.
for (const child of children) {
  child.on('exit', (code) => {
    stopAll()
    process.exitCode ??= code ?? 1
  })
}
process.on('SIGINT', stopAll)
process.on('SIGTERM', stopAll)
