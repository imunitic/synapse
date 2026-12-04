// Which image addresses a note may show, and where in the vault they point.
import type { VaultImage } from '../../shared/transport.ts'

export const IMAGE_EXTENSIONS: readonly string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp']

const MIME_BY_EXTENSION: Record<string, VaultImage['mime']> = {
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
}

const SCHEME = /^[a-z][a-z0-9+.-]*:/i

// The MIME type for a path's image extension, or null when it is not one of the five.
export function imageMime(path: string): VaultImage['mime'] | null {
  const dot = path.lastIndexOf('.')
  if (dot < 0 || dot < path.lastIndexOf('/')) return null
  return MIME_BY_EXTENSION[path.slice(dot + 1).toLowerCase()] ?? null
}

// A relative address that ends in an image extension: no scheme, not absolute, no backslash.
export function isImageAddress(address: string): boolean {
  if (address === '' || address.startsWith('/')) return false
  if (address.includes('\\') || SCHEME.test(address)) return false
  return imageMime(address) !== null
}

// The vault-relative path of an image address in the note at `notePath`, or null when it
// is not an image address or leaves the vault.
export function resolveImagePath(notePath: string, address: string): string | null {
  if (!isImageAddress(address)) return null
  const parts = notePath.split('/').slice(0, -1)
  for (const part of address.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') {
      if (parts.length === 0) return null
      parts.pop()
    } else {
      parts.push(part)
    }
  }
  return parts.join('/')
}
