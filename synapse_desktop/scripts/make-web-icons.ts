// Writes the web icons to `public/` from the desktop app's artwork (`npm run icons:web`). The output
// is committed; run this again only when `src-tauri/icons/icon.png` changes.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { decodePng, encodeIco, encodePng, onBackground, resize } from './web-icons.ts'

// `--ground` of the dark theme in `web/app/index.css`.
const GROUND = '#1b1b1f'

const root = join(import.meta.dirname, '..')
const out = join(root, 'public')
const artwork = decodePng(readFileSync(join(root, 'src-tauri', 'icons', 'icon.png')))

const files: Record<string, Buffer> = {
  'icon-192.png': encodePng(resize(artwork, 192, 192)),
  'icon-512.png': encodePng(resize(artwork, 512, 512)),
  'icon-maskable-512.png': encodePng(onBackground(artwork, 512, 0.8, GROUND)),
  'apple-touch-icon.png': encodePng(onBackground(artwork, 180, 1, GROUND)),
  'favicon.ico': encodeIco([16, 32, 48].map((size) => encodePng(resize(artwork, size, size)))),
}

mkdirSync(out, { recursive: true })
for (const [name, bytes] of Object.entries(files)) {
  writeFileSync(join(out, name), bytes)
  console.log(`public/${name} (${bytes.length} bytes)`)
}
