// How the protected frontend's files are sent: compressed when the browser accepts it, and kept by
// the browser when their names carry their content. Everything is prepared once, when the gateway
// starts, from the fixed set of files it serves.
import { createHash } from 'node:crypto'
import { brotliCompressSync, constants, gzipSync } from 'node:zlib'

export type Encoding = 'br' | 'gzip'

export interface PreparedAsset {
  readonly contentType: string
  readonly identity: Buffer
  // A hash of the file as it is on disk, which its ETags are made of.
  readonly hash: string
  readonly encoded: Partial<Record<Encoding, Buffer>>
  readonly cacheControl: string
}

// Vite names every file under /assets/ by a hash of its content: a new build is a new name, so the
// browser may keep each one. The page that names them, '/', is never kept, so that a deploy and a
// sign-out take effect at the next load. The root files (the web app manifest, the service worker
// and the icons) keep fixed names, so the browser may keep them but must ask again before each use.
// `private` keeps shared caches out in every case.
export const IMMUTABLE_CACHE = 'private, max-age=31536000, immutable'
export const NO_STORE = 'private, no-store'
export const NO_CACHE = 'private, no-cache'

function cacheControlOf(path: string): string {
  if (path.startsWith('/assets/')) return IMMUTABLE_CACHE
  if (path === '/') return NO_STORE
  return NO_CACHE
}

// Types worth compressing; images and fonts are compressed already.
function compressible(contentType: string): boolean {
  const type = contentType.split(';')[0]?.trim() ?? ''
  return (
    type.startsWith('text/') ||
    type === 'application/json' ||
    type === 'image/svg+xml' ||
    type === 'application/wasm'
  )
}

export function prepareAsset(
  path: string,
  content: Buffer | string,
  contentType: string,
): PreparedAsset {
  const identity = Buffer.isBuffer(content) ? content : Buffer.from(content)
  const hash = createHash('sha256').update(identity).digest('base64url')
  const encoded: Partial<Record<Encoding, Buffer>> = {}
  // Small files gain nothing worth the header.
  if (compressible(contentType) && identity.length >= 1024) {
    const br = brotliCompressSync(identity, {
      params: {
        [constants.BROTLI_PARAM_QUALITY]: constants.BROTLI_MAX_QUALITY,
        [constants.BROTLI_PARAM_SIZE_HINT]: identity.length,
      },
    })
    if (br.length < identity.length) encoded.br = br
    const gzip = gzipSync(identity, { level: 9 })
    if (gzip.length < identity.length) encoded.gzip = gzip
  }
  return {
    contentType,
    identity,
    hash,
    encoded,
    cacheControl: cacheControlOf(path),
  }
}

// The encoding to send for an Accept-Encoding header: Brotli, then gzip, among those the browser
// accepts with a weight above zero and that the file has; null for the file as it is.
export function chooseEncoding(
  acceptEncoding: string | undefined,
  available: Partial<Record<Encoding, Buffer>>,
): Encoding | null {
  if (acceptEncoding === undefined) return null
  const weights = new Map<string, number>()
  for (const part of acceptEncoding.split(',')) {
    const [name, ...parameters] = part.trim().toLowerCase().split(';')
    if (!name) continue
    let weight = 1
    for (const parameter of parameters) {
      const [key, value] = parameter.trim().split('=')
      if (key === 'q') weight = Number(value)
    }
    weights.set(name, Number.isFinite(weight) ? weight : 0)
  }
  const accepts = (encoding: Encoding) =>
    (weights.get(encoding) ?? weights.get('*') ?? 0) > 0 && available[encoding] !== undefined
  if (accepts('br')) return 'br'
  if (accepts('gzip')) return 'gzip'
  return null
}

// The strong ETag of one representation: each encoding of a file is a representation of its own.
export function etagOf(asset: PreparedAsset, encoding: Encoding | null): string {
  return encoding === null ? `"${asset.hash}"` : `"${asset.hash}-${encoding}"`
}

// Whether If-None-Match names an ETag of any representation of the file, compared weakly as RFC
// 9110 has it for GET: they all hold the same content.
export function notModified(ifNoneMatch: string | undefined, asset: PreparedAsset): boolean {
  if (ifNoneMatch === undefined) return false
  const known = new Set([null, 'br', 'gzip'].map((e) => etagOf(asset, e as Encoding | null)))
  return ifNoneMatch
    .split(',')
    .map((tag) => tag.trim().replace(/^W\//, ''))
    .some((tag) => tag === '*' || known.has(tag))
}
