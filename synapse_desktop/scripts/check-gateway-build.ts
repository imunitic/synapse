// Build-time smoke test for the *real* Vite output, not synthetic fixtures.
// Does not start a gateway listener or enable remote hosting.
import assert from 'node:assert/strict'
import { join } from 'node:path'
import { ROOT_FILES, loadViteProtectedAssets } from '../server/gateway-vite-assets.ts'
import { BUILD_PLACEHOLDER } from './vite-service-worker.ts'

const dist = join(import.meta.dirname, '..', 'dist')
const assets = await loadViteProtectedAssets(dist)
const index = assets.get('/')
assert.ok(index, 'Vite build is missing an authenticated index')
const html = index.content.toString()
assert.match(html, /<div id="root"><\/div>/, 'Vite index is missing the app root')
assert.ok(
  [...assets.keys()].some((path) => path.startsWith('/assets/') && path.endsWith('.js')),
  'Vite build is missing a protected JavaScript bundle',
)
assert.ok(
  [...assets.keys()].some((path) => path.startsWith('/assets/') && path.endsWith('.css')),
  'Vite build is missing protected CSS',
)
assert.match(
  html,
  /<link rel="manifest" href="\/manifest\.webmanifest" crossorigin="use-credentials"/,
  'Vite index is missing the credentialed manifest link',
)
for (const name of ROOT_FILES) {
  assert.ok(assets.has(`/${name}`), `Vite build is missing the root file ${name}`)
}
const manifest = assets.get('/manifest.webmanifest')
assert.ok(manifest, 'Vite build is missing the web app manifest')
const parsed = JSON.parse(manifest.content.toString()) as { display?: unknown }
assert.equal(parsed.display, 'standalone', 'web app manifest must use standalone display')
const worker = assets.get('/sw.js')
assert.ok(worker, 'Vite build is missing the service worker')
const workerSource = worker.content.toString()
assert.ok(!workerSource.includes(BUILD_PLACEHOLDER), 'service worker build name was not stamped')
assert.match(
  workerSource,
  /synapse-assets-[A-Za-z0-9_-]{16}/,
  'service worker is missing its build cache name',
)
assert.ok(!assets.has('/.vite/manifest.json'), 'internal Vite manifest must never be served')
console.log(`Verified ${assets.size} protected production assets against Vite output`)
