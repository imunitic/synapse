// One image of the vault, read through `synapse vault-read` and handed back as base64.

import { HostError } from '../shared/dispatch.ts'
import type { AppConfig, VaultImage } from '../shared/transport.ts'
import type { CliBytesRunner } from './cli.ts'

const MIME_BY_EXTENSION: Record<string, VaultImage['mime']> = {
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
}

function mimeOf(path: string): VaultImage['mime'] | null {
  const dot = path.lastIndexOf('.')
  if (dot < 0 || dot < path.lastIndexOf('/')) return null
  return MIME_BY_EXTENSION[path.slice(dot + 1).toLowerCase()] ?? null
}

// The reason a vault-relative image path is refused, or null when it may be read.
export function refuseImagePath(path: string): string | null {
  if (path === '') return 'the path is empty'
  if (path.startsWith('/') || /^[A-Za-z]:/.test(path)) return 'the path must be relative'
  if (path.includes('\\') || path.includes('\0')) return 'the path holds a backslash or a NUL'
  if (path.split('/').includes('..')) return 'the path must stay inside the vault'
  if (mimeOf(path) === null) return 'only a PNG, JPEG, GIF or WebP image can be read'
  return null
}

// An image of the vault, refused when the path is not one of an image or the file is too large.
export async function vaultImage(
  path: string,
  config: AppConfig,
  run: CliBytesRunner,
): Promise<VaultImage> {
  const refusal = refuseImagePath(path)
  if (refusal !== null) throw new HostError('bad_request', refusal)
  const mime = mimeOf(path) as VaultImage['mime']
  const result = await run({ binary: 'synapse', args: ['vault-read', path], config })
  if (result.tooLarge) throw new HostError('too_large', 'the image is larger than 10 MB')
  if (result.code !== 0) {
    throw new HostError('not_found', result.stderr.trim() || `${path} could not be read`)
  }
  return { mime, base64: result.stdout.toString('base64') }
}
