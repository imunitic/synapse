import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { cardFolder, cardRecords, isCardRecords } from './card-folder.ts'

describe('cardFolder', () => {
  let workDir: string

  beforeEach(async () => {
    workDir = await mkdtemp(join(tmpdir(), 'card-folder-'))
  })

  afterEach(async () => {
    await rm(workDir, { recursive: true, force: true })
  })

  it('makes the folder under home', async () => {
    const folder = await cardFolder(workDir, 'card-1')
    expect(folder).toBe(join(workDir, 'home', 'card-1'))
    expect((await stat(folder)).isDirectory()).toBe(true)
  })

  it('answers an existing folder unchanged', async () => {
    const folder = await cardFolder(workDir, 'card-1')
    await writeFile(join(folder, 'kept.txt'), 'kept')
    expect(await cardFolder(workDir, 'card-1')).toBe(folder)
    expect(await readFile(join(folder, 'kept.txt'), 'utf8')).toBe('kept')
  })

  it('refuses a card id with a separator or a dot', async () => {
    for (const card of ['../x', 'a/b', 'a.b', '']) {
      await expect(cardFolder(workDir, card)).rejects.toThrow()
    }
    await expect(stat(join(workDir, 'home'))).rejects.toThrow()
  })
})

describe('cardRecords', () => {
  let workDir: string

  beforeEach(async () => {
    workDir = await mkdtemp(join(tmpdir(), 'card-records-'))
  })

  afterEach(async () => {
    await rm(workDir, { recursive: true, force: true })
  })

  it('makes the folder under home-records', async () => {
    const folder = await cardRecords(workDir, 'card-1')
    expect(folder).toBe(join(workDir, 'home-records', 'card-1'))
    expect((await stat(folder)).isDirectory()).toBe(true)
  })

  it('refuses a card id with a separator or a dot', async () => {
    for (const card of ['../x', 'a/b', 'a.b', '']) {
      await expect(cardRecords(workDir, card)).rejects.toThrow()
    }
    await expect(stat(join(workDir, 'home-records'))).rejects.toThrow()
  })
})

describe('isCardRecords', () => {
  it('is true only for a card folder directly under home-records of the work directory', () => {
    expect(isCardRecords('/w', '/w/home-records/card-1')).toBe(true)
    for (const other of [
      '/w/home-records',
      '/w/home-records/a/b',
      '/w/home-records/../x',
      '/w/home/card-1',
      '/w/pipelines',
      '/x/home-records/card-1',
      'home-records/card-1',
    ]) {
      expect(isCardRecords('/w', other), other).toBe(false)
    }
  })
})
