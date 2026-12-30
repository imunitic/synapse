// The build name stamped into the service worker, and the plugin that writes it into the build.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import {
  BUILD_PLACEHOLDER,
  buildName,
  serviceWorkerBuildName,
  stampServiceWorker,
} from './vite-service-worker.ts'

const manifest = Buffer.from('{"index.html":{"file":"assets/index-abc.js"}}')
const source = `const CACHE = '${BUILD_PLACEHOLDER}'\nself.addEventListener('install', () => {})\n`

describe('buildName', () => {
  it('gives the same name for the same manifest and a different one for a changed manifest', () => {
    expect(buildName(manifest)).toBe(buildName(Buffer.from(manifest)))
    expect(buildName(manifest)).not.toBe(buildName(Buffer.from('{"index.html":{}}')))
    expect(buildName(manifest)).toMatch(/^synapse-assets-[A-Za-z0-9_-]{16}$/)
  })
})

describe('stampServiceWorker', () => {
  it('replaces the placeholder with the build name', () => {
    const stamped = stampServiceWorker(source, manifest)
    expect(stamped).not.toContain(BUILD_PLACEHOLDER)
    expect(stamped).toContain(`const CACHE = '${buildName(manifest)}'`)
  })

  it('throws when the placeholder is missing or occurs twice', () => {
    expect(() => stampServiceWorker('const CACHE = "x"', manifest)).toThrow(/exactly once/)
    expect(() => stampServiceWorker(source + source, manifest)).toThrow(/exactly once/)
  })
})

describe('serviceWorkerBuildName', () => {
  const dirs: string[] = []
  afterEach(() => {
    for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true })
  })

  function run(files: { manifest?: boolean; worker?: boolean }): string {
    const root = mkdtempSync(join(tmpdir(), 'sw-stamp-'))
    dirs.push(root)
    const outDir = join(root, 'dist')
    mkdirSync(join(outDir, '.vite'), { recursive: true })
    if (files.manifest !== false) writeFileSync(join(outDir, '.vite', 'manifest.json'), manifest)
    if (files.worker !== false) writeFileSync(join(outDir, 'sw.js'), source)
    const plugin = serviceWorkerBuildName() as unknown as {
      apply: unknown
      configResolved: (config: { root: string; build: { outDir: string } }) => void
      closeBundle: () => void
    }
    expect(plugin.apply).toBe('build')
    plugin.configResolved({ root, build: { outDir: 'dist' } })
    plugin.closeBundle()
    return readFileSync(join(outDir, 'sw.js'), 'utf8')
  }

  it('stamps the built sw.js from the Vite manifest', () => {
    expect(run({})).toBe(stampServiceWorker(source, manifest))
  })

  it('throws when the manifest or sw.js is missing', () => {
    expect(() => run({ manifest: false })).toThrow()
    expect(() => run({ worker: false })).toThrow()
  })
})
