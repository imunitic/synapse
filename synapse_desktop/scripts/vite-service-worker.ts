// A Vite build plugin that stamps the service worker's cache name. `public/sw.js` holds the
// placeholder `__SYNAPSE_BUILD__` once; after the bundle is written, the plugin replaces it in
// `<outDir>/sw.js` with a name derived from the Vite manifest, so every build that changes an
// asset gets a new cache and the worker drops the old one on activate.
import { createHash } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import type { Plugin } from 'vite'

export const BUILD_PLACEHOLDER = '__SYNAPSE_BUILD__'

/** `synapse-assets-` and the first 16 characters of the base64url SHA-256 of the manifest. */
export function buildName(viteManifest: Buffer): string {
  const digest = createHash('sha256').update(viteManifest).digest('base64url')
  return `synapse-assets-${digest.slice(0, 16)}`
}

/** Replaces the single placeholder in `source`; throws unless it occurs exactly once. */
export function stampServiceWorker(source: string, viteManifest: Buffer): string {
  const count = source.split(BUILD_PLACEHOLDER).length - 1
  if (count !== 1) {
    throw new Error(`sw.js must contain ${BUILD_PLACEHOLDER} exactly once, found ${count}`)
  }
  return source.replace(BUILD_PLACEHOLDER, buildName(viteManifest))
}

export function serviceWorkerBuildName(): Plugin {
  let outDir = ''
  return {
    name: 'synapse-service-worker-build-name',
    apply: 'build',
    configResolved(config) {
      outDir = resolve(config.root, config.build.outDir)
    },
    closeBundle() {
      // readFileSync throws when either file is missing, which fails the build.
      const viteManifest = readFileSync(resolve(outDir, '.vite', 'manifest.json'))
      const workerPath = resolve(outDir, 'sw.js')
      const source = readFileSync(workerPath, 'utf8')
      writeFileSync(workerPath, stampServiceWorker(source, viteManifest))
    },
  }
}
