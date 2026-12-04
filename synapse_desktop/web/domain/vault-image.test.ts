import { describe, expect, it } from 'vitest'
import { IMAGE_EXTENSIONS, imageMime, isImageAddress, resolveImagePath } from './vault-image.ts'

describe('imageMime', () => {
  it('gives the MIME type of the five extensions, whatever the case', () => {
    expect(IMAGE_EXTENSIONS).toEqual(['png', 'jpg', 'jpeg', 'gif', 'webp'])
    expect(imageMime('a.png')).toBe('image/png')
    expect(imageMime('a.jpg')).toBe('image/jpeg')
    expect(imageMime('a.JPEG')).toBe('image/jpeg')
    expect(imageMime('a.gif')).toBe('image/gif')
    expect(imageMime('a.webp')).toBe('image/webp')
  })

  it('gives null for any other extension, or none', () => {
    expect(imageMime('a.svg')).toBeNull()
    expect(imageMime('a.md')).toBeNull()
    expect(imageMime('png')).toBeNull()
    expect(imageMime('dir.png/a')).toBeNull()
  })
})

describe('isImageAddress', () => {
  it('takes a relative address with an image extension', () => {
    expect(isImageAddress('a.png')).toBe(true)
    expect(isImageAddress('A.PNG')).toBe(true)
    expect(isImageAddress('../assets/a.png')).toBe(true)
  })

  it('refuses an absolute address, a scheme, a backslash or another extension', () => {
    expect(isImageAddress('')).toBe(false)
    expect(isImageAddress('/a.png')).toBe(false)
    expect(isImageAddress('https://x/a.png')).toBe(false)
    expect(isImageAddress('data:image/png;base64,AAAA.png')).toBe(false)
    expect(isImageAddress('a\\b.png')).toBe(false)
    expect(isImageAddress('a.svg')).toBe(false)
    expect(isImageAddress('a.md')).toBe(false)
  })
})

describe('resolveImagePath', () => {
  it('joins the address to the note folder and folds . and ..', () => {
    expect(resolveImagePath('work/x.md', '../assets/a.png')).toBe('assets/a.png')
    expect(resolveImagePath('x.md', 'assets/a.png')).toBe('assets/a.png')
    expect(resolveImagePath('work/x.md', './a.png')).toBe('work/a.png')
  })

  it('gives null for an address that leaves the vault', () => {
    expect(resolveImagePath('work/x.md', '../../a.png')).toBeNull()
    expect(resolveImagePath('x.md', '../a.png')).toBeNull()
  })

  it('gives null for an address that is not an image address', () => {
    expect(resolveImagePath('work/x.md', '/a.png')).toBeNull()
    expect(resolveImagePath('work/x.md', 'https://x/a.png')).toBeNull()
    expect(resolveImagePath('work/x.md', 'a\\b.png')).toBeNull()
    expect(resolveImagePath('work/x.md', 'a.svg')).toBeNull()
    expect(resolveImagePath('work/x.md', 'a.md')).toBeNull()
  })
})
