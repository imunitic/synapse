import { describe, expect, it } from 'vitest'
import { chooseEncoding, etagOf, notModified, prepareAsset } from './gateway-asset-encodings.ts'

const both = { br: Buffer.from('b'), gzip: Buffer.from('g') }

describe('chooseEncoding', () => {
  it('prefers Brotli, then gzip, among what is accepted and there', () => {
    expect(chooseEncoding('gzip, deflate, br', both)).toBe('br')
    expect(chooseEncoding('gzip', both)).toBe('gzip')
    expect(chooseEncoding('br', { gzip: both.gzip })).toBeNull()
    expect(chooseEncoding('deflate', both)).toBeNull()
    expect(chooseEncoding(undefined, both)).toBeNull()
  })

  it('reads weights, and a weight of zero refuses', () => {
    expect(chooseEncoding('br;q=0, gzip;q=0.5', both)).toBe('gzip')
    expect(chooseEncoding('BR; Q=0.1', both)).toBe('br')
    expect(chooseEncoding('*', both)).toBe('br')
    expect(chooseEncoding('*, br;q=0', both)).toBe('gzip')
    expect(chooseEncoding('gzip;q=nonsense', both)).toBeNull()
  })
})

describe('prepareAsset', () => {
  const big = 'body { color: red }\n'.repeat(200)

  it('keeps hashed assets for a year and never the page', () => {
    expect(prepareAsset('/assets/a.css', big, 'text/css').cacheControl).toBe(
      'private, max-age=31536000, immutable',
    )
    expect(prepareAsset('/', big, 'text/html').cacheControl).toBe('private, no-store')
  })

  it('makes the browser ask again before it uses a root file', () => {
    expect(prepareAsset('/sw.js', big, 'text/javascript').cacheControl).toBe('private, no-cache')
    expect(
      prepareAsset('/manifest.webmanifest', '{}', 'application/manifest+json').cacheControl,
    ).toBe('private, no-cache')
    expect(prepareAsset('/', big, 'text/html').cacheControl).toBe('private, no-store')
  })

  it('compresses text and leaves images and small files as they are', () => {
    expect(
      Object.keys(prepareAsset('/assets/a.css', big, 'text/css; charset=utf-8').encoded),
    ).toEqual(['br', 'gzip'])
    expect(prepareAsset('/assets/a.png', Buffer.alloc(4096), 'image/png').encoded).toEqual({})
    expect(prepareAsset('/assets/a.css', 'a{}', 'text/css').encoded).toEqual({})
  })
})

describe('notModified', () => {
  const asset = prepareAsset('/assets/a.css', 'body { color: red }\n'.repeat(200), 'text/css')

  it('matches an ETag of any of its representations, weak or strong', () => {
    expect(notModified(etagOf(asset, 'br'), asset)).toBe(true)
    expect(notModified(`W/${etagOf(asset, null)}`, asset)).toBe(true)
    expect(notModified(`"other", ${etagOf(asset, 'gzip')}`, asset)).toBe(true)
    expect(notModified('*', asset)).toBe(true)
  })

  it('does not match another file or nothing', () => {
    expect(notModified('"other"', asset)).toBe(false)
    expect(notModified(undefined, asset)).toBe(false)
  })
})
