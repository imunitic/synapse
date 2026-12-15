import { describe, expect, it } from 'vitest'
import type { ChangedFileBytes } from '../../shared/changes.ts'
import type { ChangedFile } from './changes.ts'
import { readDiskText, readFileTexts, type TextFiles } from './file-texts.ts'

function changed(
  status: ChangedFile['status'],
  path: string,
  oldPath: string | null = null,
): ChangedFile {
  return { path, oldPath, status, added: 1, removed: 1, binary: false, deferred: false }
}

function fileBytes(bytes: Uint8Array): ChangedFileBytes {
  return { size: bytes.length, base64: btoa(String.fromCharCode(...bytes)) }
}

function bytesOf(text: string): ChangedFileBytes {
  return fileBytes(new TextEncoder().encode(text))
}

const TOO_LARGE: ChangedFileBytes = { size: 6 * 1024 * 1024, base64: null }

// A reader of the given versions, by side and path, that records what it is asked for; it fails for
// any other version.
function reading(versions: Record<string, ChangedFileBytes>) {
  const asked: string[] = []
  const read: TextFiles['read'] = async (side, path) => {
    const version = `${side} ${path}`
    asked.push(version)
    const bytes = versions[version]
    if (bytes === undefined) throw new Error(`no ${version}`)
    return bytes
  }
  return { asked, read }
}

describe('readDiskText', () => {
  const host = (bytes: ChangedFileBytes, asked: unknown[][] = []) => ({
    readChangedFile: async (...args: unknown[]) => {
      asked.push(args)
      return bytes
    },
  })

  it('reads the file on disk', async () => {
    const asked: unknown[][] = []
    expect(await readDiskText(host(bytesOf('é\n'), asked), '/work/shop', 'a/b.ts')).toBe('é\n')
    expect(asked).toEqual([['/work/shop', 'a/b.ts']])
  })

  it('says why a file that is too large or binary is not shown', async () => {
    await expect(readDiskText(host(TOO_LARGE), '/work/shop', 'a')).rejects.toThrow(
      'This file is over 5 MB, too large to show.',
    )
    await expect(
      readDiskText(host(fileBytes(new Uint8Array([1, 0, 2]))), '/work/shop', 'a'),
    ).rejects.toThrow('This is a binary file, which cannot be shown as text.')
  })
})

describe('readFileTexts', () => {
  it('reads both versions of a modified file at its path', async () => {
    const { asked, read } = reading({
      'old a/b.ts': bytesOf('one\n'),
      'new a/b.ts': bytesOf('two\n'),
    })
    expect(await readFileTexts(read, changed('modified', 'a/b.ts'))).toEqual({
      old: { path: 'a/b.ts', text: 'one\n' },
      new: { path: 'a/b.ts', text: 'two\n' },
    })
    expect(asked).toEqual(['old a/b.ts', 'new a/b.ts'])
  })

  it('reads only the new version of an added file', async () => {
    const { asked, read } = reading({ 'new a.ts': bytesOf('new') })
    expect(await readFileTexts(read, changed('added', 'a.ts'))).toEqual({
      old: null,
      new: { path: 'a.ts', text: 'new' },
    })
    expect(asked).toEqual(['new a.ts'])
  })

  it('reads only the old version of a deleted file', async () => {
    const { asked, read } = reading({ 'old a.ts': bytesOf('old') })
    expect(await readFileTexts(read, changed('deleted', 'a.ts'))).toEqual({
      old: { path: 'a.ts', text: 'old' },
      new: null,
    })
    expect(asked).toEqual(['old a.ts'])
  })

  it('reads the old version of a renamed file where it was', async () => {
    const { asked, read } = reading({ 'old a.js': bytesOf('old'), 'new b.ts': bytesOf('new') })
    expect(await readFileTexts(read, changed('renamed', 'b.ts', 'a.js'))).toEqual({
      old: { path: 'a.js', text: 'old' },
      new: { path: 'b.ts', text: 'new' },
    })
    expect(asked).toEqual(['old a.js', 'new b.ts'])
  })

  it('gives an empty file as an empty text', async () => {
    const { read } = reading({ 'new a.ts': bytesOf('') })
    expect((await readFileTexts(read, changed('added', 'a.ts')))?.new?.text).toBe('')
  })

  it.each(['čćžšđ 漢字 😀\r\n', '﻿using System;\n'])('decodes %j as UTF-8', async (text) => {
    const { read } = reading({ 'new a.cs': bytesOf(text) })
    expect((await readFileTexts(read, changed('added', 'a.cs')))?.new?.text).toBe(text)
  })

  it('decodes bytes that are not UTF-8 with a replacement character', async () => {
    const latin1 = fileBytes(Uint8Array.of(0x61, 0xe9, 0x62))
    const { read } = reading({ 'new a.txt': latin1 })
    expect((await readFileTexts(read, changed('added', 'a.txt')))?.new?.text).toBe('a�b')
  })

  it.each([
    ['over the limit', TOO_LARGE],
    ['with a NUL byte', bytesOf('a\0b')],
  ])('is null when either version is one %s', async (_what, bytes) => {
    const text = bytesOf('text')
    const file = changed('modified', 'a')
    expect(await readFileTexts(reading({ 'old a': bytes, 'new a': text }).read, file)).toBeNull()
    expect(await readFileTexts(reading({ 'old a': text, 'new a': bytes }).read, file)).toBeNull()
  })

  it('rejects when a read fails', async () => {
    const { read } = reading({ 'old a': bytesOf('text') })
    await expect(readFileTexts(read, changed('modified', 'a'))).rejects.toThrow('no new a')
  })
})
