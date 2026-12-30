// Installs the GitHub CLI from its latest release into the user's home.
//
//   node synapse-gh-install.mjs <release-api-url> <target-binary>
//
// Downloads the linux archive for this architecture and the release's
// checksums file, refuses an archive whose SHA-256 does not match, and
// replaces the target binary atomically. Used by `synapse-harnesses update gh`.
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync,
  copyFileSync,
  mkdirSync,
  mkdtempSync,
  renameSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'

const [releaseUrl, target] = process.argv.slice(2)
if (!releaseUrl || !target) {
  console.error('usage: synapse-gh-install.mjs <release-api-url> <target-binary>')
  process.exit(2)
}
const arch = { x64: 'amd64', arm64: 'arm64' }[process.arch]
if (!arch) {
  console.error(`unsupported architecture: ${process.arch}`)
  process.exit(1)
}

async function get(url) {
  const response = await fetch(url, {
    headers: { Accept: 'application/octet-stream, application/json' },
  })
  if (!response.ok) throw new Error(`download failed: ${response.status} ${url}`)
  return Buffer.from(await response.arrayBuffer())
}

const release = JSON.parse((await get(releaseUrl)).toString('utf8'))
const version = String(release.tag_name ?? '').replace(/^v/, '')
if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error('release has no usable version')
const archiveName = `gh_${version}_linux_${arch}.tar.gz`
const asset = (name) => {
  const found = (release.assets ?? []).find((a) => a.name === name)
  if (!found?.browser_download_url) throw new Error(`release has no ${name}`)
  return found.browser_download_url
}
const archive = await get(asset(archiveName))
const checksums = (await get(asset(`gh_${version}_checksums.txt`))).toString('utf8')
const expected = checksums
  .split('\n')
  .map((line) => line.trim().split(/\s+/))
  .find(([, name]) => name === archiveName)?.[0]
const actual = createHash('sha256').update(archive).digest('hex')
if (!expected || expected !== actual) throw new Error(`checksum mismatch for ${archiveName}`)

const work = mkdtempSync(join(tmpdir(), 'gh-install-'))
try {
  writeFileSync(join(work, archiveName), archive)
  execFileSync('tar', ['-xzf', join(work, archiveName), '-C', work])
  mkdirSync(dirname(target), { recursive: true })
  const staged = `${target}.new`
  copyFileSync(join(work, `gh_${version}_linux_${arch}`, 'bin', 'gh'), staged)
  chmodSync(staged, 0o755)
  renameSync(staged, target)
  console.error(`installed gh ${version} in ${dirname(target)}`)
} finally {
  rmSync(work, { recursive: true, force: true })
}
