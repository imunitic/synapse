import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { cardFolder } from './card-folder.ts'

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
