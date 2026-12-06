import { describe, expect, it } from 'vitest'
import { fileSizeText, imageFiles, imageVersions, offersOpen } from './change-image.ts'
import { changeSet, type ChangedFile } from './changes.ts'

function changed(
  status: ChangedFile['status'],
  path: string,
  oldPath: string | null = null,
): ChangedFile {
  return { path, oldPath, status, added: null, removed: null, binary: true, deferred: false }
}

describe('imageVersions', () => {
  it('has the old and the new version of a modified file, at its path', () => {
    expect(imageVersions(changed('modified', 'a/b.png'))).toEqual([
      { side: 'old', path: 'a/b.png', mime: 'image/png', openable: true },
      { side: 'new', path: 'a/b.png', mime: 'image/png', openable: true },
    ])
  })

  it('has each version of a renamed file at its own path', () => {
    expect(imageVersions(changed('renamed', 'new/b.jpg', 'old/a.png'))).toEqual([
      { side: 'old', path: 'old/a.png', mime: 'image/png', openable: true },
      { side: 'new', path: 'new/b.jpg', mime: 'image/jpeg', openable: true },
    ])
  })

  it('has only the new version of an added file and the old one of a deleted file', () => {
    expect(imageVersions(changed('added', 'a.gif'))).toEqual([
      { side: 'new', path: 'a.gif', mime: 'image/gif', openable: true },
    ])
    expect(imageVersions(changed('deleted', 'a.webp'))).toEqual([
      { side: 'old', path: 'a.webp', mime: 'image/webp', openable: true },
    ])
  })

  it.each([
    ['png', 'image/png', true],
    ['jpg', 'image/jpeg', true],
    ['jpeg', 'image/jpeg', true],
    ['gif', 'image/gif', true],
    ['webp', 'image/webp', true],
    ['svg', 'image/svg+xml', false],
  ])('knows a %s file in either case', (extension, mime, openable) => {
    for (const path of [`a.${extension}`, `A.${extension.toUpperCase()}`]) {
      expect(imageVersions(changed('added', path))).toEqual([{ side: 'new', path, mime, openable }])
    }
  })

  it('goes by the extension, not by whether git calls the file binary', () => {
    const { files } = changeSet(
      `diff --git a/a.svg b/a.svg
--- a/a.svg
+++ b/a.svg
@@ -1 +1 @@
-<svg/>
+<svg></svg>
diff --git a/old.png b/new.png
similarity index 100%
rename from old.png
rename to new.png
`,
      [],
    )
    expect(files.map((file) => imageVersions(file)?.map((v) => v.path))).toEqual([
      ['a.svg', 'a.svg'],
      ['old.png', 'new.png'],
    ])
    expect(files.every((file) => !file.binary)).toBe(true)
  })

  it('is null for a file that is not an image', () => {
    for (const path of ['a.bin', 'a.bmp', 'png', 'svg', 'dir.png/a', 'dir.svg/a', 'a.png.txt']) {
      expect(imageVersions(changed('modified', path))).toBeNull()
    }
  })

  it('is null for a file renamed to or from another kind of file', () => {
    expect(imageVersions(changed('renamed', 'a.png', 'a.bin'))).toBeNull()
    expect(imageVersions(changed('renamed', 'a.bin', 'a.svg'))).toBeNull()
  })
})

describe('offersOpen', () => {
  const large = { size: 6 * 1024 * 1024, base64: null }
  const small = { size: 3, base64: 'AAAA' }

  it.each(['png', 'jpg', 'jpeg', 'gif', 'webp', 'PNG'])(
    'offers a %s version only when it is too large to show',
    (extension) => {
      const [version] = imageVersions(changed('added', `a.${extension}`))!
      expect(offersOpen(version!, large)).toBe(true)
      expect(offersOpen(version!, small)).toBe(false)
    },
  )

  it('never offers an SVG', () => {
    const [version] = imageVersions(changed('added', 'a.svg'))!
    expect(offersOpen(version!, large)).toBe(false)
  })
})

describe('imageFiles', () => {
  function recording() {
    const asked: unknown[][] = []
    const host = {
      readChangedFile: async (...args: unknown[]) => {
        asked.push(['read', ...args])
        return { size: 0, base64: '' }
      },
      openChangedFile: async (...args: unknown[]) => {
        asked.push(['open', ...args])
      },
    }
    return { asked, host }
  }

  it('in the Changes tab asks for the old version in the commit and the new one on disk', async () => {
    const { asked, host } = recording()
    const files = imageFiles(host, '/repo', { before: 'abc1234' })
    for (const ask of [files.read, files.open]) {
      await ask('old', 'a.png')
      await ask('new', 'b.png')
    }
    expect(asked).toEqual([
      ['read', '/repo', 'a.png', { at: 'abc1234' }],
      ['read', '/repo', 'b.png', undefined],
      ['open', '/repo', 'a.png', { at: 'abc1234' }],
      ['open', '/repo', 'b.png', undefined],
    ])
  })

  it('in the Git tab asks for both versions in the commit, the old one in its parent', async () => {
    const { asked, host } = recording()
    const files = imageFiles(host, '/repo', { commit: 'def5678' })
    for (const ask of [files.read, files.open]) {
      await ask('old', 'a.png')
      await ask('new', 'b.png')
    }
    expect(asked).toEqual([
      ['read', '/repo', 'a.png', { at: 'def5678', parent: true }],
      ['read', '/repo', 'b.png', { at: 'def5678', parent: false }],
      ['open', '/repo', 'a.png', { at: 'def5678', parent: true }],
      ['open', '/repo', 'b.png', { at: 'def5678', parent: false }],
    ])
  })
})

describe('fileSizeText', () => {
  it.each([
    [0, '0 bytes'],
    [1, '1 byte'],
    [1023, '1023 bytes'],
    [1024, '1 KB'],
    [1536, '1.5 KB'],
    [1024 * 1024 - 52, '1023.9 KB'],
    [1024 * 1024 - 51, '1 MB'],
    [1024 * 1024, '1 MB'],
    [5 * 1024 * 1024, '5 MB'],
    [1024 ** 3 - 1, '1 GB'],
    [1024 ** 3, '1 GB'],
    [2048 * 1024 ** 3, '2048 GB'],
  ])('writes %i as %s', (bytes, text) => {
    expect(fileSizeText(bytes)).toBe(text)
  })
})
