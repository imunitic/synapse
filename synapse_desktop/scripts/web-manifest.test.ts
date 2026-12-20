// The web app manifest that makes the private PWA installable, and the icons it names.
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'

const publicDir = join(import.meta.dirname, '..', 'public')

interface Icon {
  readonly src: string
  readonly sizes: string
  readonly type: string
  readonly purpose?: string
}

const manifest = JSON.parse(readFileSync(join(publicDir, 'manifest.webmanifest'), 'utf8')) as {
  icons: Icon[]
}

describe('manifest.webmanifest', () => {
  it('holds exactly the fields of a standalone Synapse app', () => {
    expect(manifest).toEqual({
      name: 'Synapse',
      short_name: 'Synapse',
      id: '/',
      start_url: '/',
      scope: '/',
      display: 'standalone',
      theme_color: '#1b1b1f',
      background_color: '#1b1b1f',
      icons: [
        { src: '/icon-192.png', sizes: '192x192', type: 'image/png' },
        { src: '/icon-512.png', sizes: '512x512', type: 'image/png' },
        {
          src: '/icon-maskable-512.png',
          sizes: '512x512',
          type: 'image/png',
          purpose: 'maskable',
        },
      ],
    })
  })

  it.each(manifest.icons)('names an icon $src that exists at its stated size', (icon) => {
    const file = join(publicDir, icon.src.slice(1))
    expect(existsSync(file)).toBe(true)
    const bytes = readFileSync(file)
    expect(bytes.subarray(12, 16).toString('latin1')).toBe('IHDR')
    expect(`${bytes.readUInt32BE(16)}x${bytes.readUInt32BE(20)}`).toBe(icon.sizes)
  })
})
