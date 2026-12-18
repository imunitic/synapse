import { mkdir, mkdtemp, readFile, readdir, rm, stat, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { handleMessage, type Context } from './calls.ts'
import type { CliRun } from './cli.ts'
import { createNoteRuns } from './note-runs.ts'

let dir: string
let vault: string
let asked: CliRun[]
let context: Context

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-views-'))
  vault = join(dir, 'vault')
  await mkdir(vault, { recursive: true })
  asked = []
  context = {
    environment: { env: {}, home: dir },
    configFile: join(dir, 'config.json'),
    // `synapse config list` names the vault.
    runCli: async (run) => {
      asked.push(run)
      const settings = { settings: [{ key: 'SYNAPSE_VAULT_DIR', value: vault }] }
      return { code: 0, stdout: JSON.stringify(settings), stderr: '' }
    },
    agent: () => Promise.reject(new Error('not used')),
    noteSession: () => Promise.reject(new Error('not used')),
    noteRuns: createNoteRuns(),
    openFile: () => Promise.reject(new Error('not used')),
    runs: {
      start: () => Promise.reject(new Error('not used')),
      continueRun: () => Promise.reject(new Error('not used')),
      stop: () => undefined,
      stopAll: () => undefined,
    },
  }
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

const write = (params: unknown) => handleMessage('view.write', params, context)

describe('view.write', () => {
  it('makes a view and a report in their folders of .synapse/, and the folders with them', async () => {
    const view = join(vault, '.synapse', 'views', 'Mine.synapse')
    const report = join(vault, '.synapse', 'reports', 'Daily.synapse')
    expect(await write({ mode: 'new', kind: 'view', id: 'Mine', text: 'View Mine' })).toEqual({
      path: view,
    })
    expect(await write({ mode: 'new', kind: 'report', id: 'Daily', text: 'Report Daily' })).toEqual(
      { path: report },
    )
    expect(await readFile(view, 'utf8')).toBe('View Mine')
    expect(await readFile(report, 'utf8')).toBe('Report Daily')
    expect(asked[0]?.args).toEqual(['config', 'list', '--format', 'json'])
  })

  it('never makes a new file over one that is there', async () => {
    await write({ mode: 'new', kind: 'view', id: 'Mine', text: 'first' })
    await expect(
      write({ mode: 'new', kind: 'view', id: 'Mine', text: 'second' }),
    ).rejects.toMatchObject({ code: 'conflict' })
    expect(await readFile(join(vault, '.synapse', 'views', 'Mine.synapse'), 'utf8')).toBe('first')
  })

  it('replaces the text when the file is as it was read, and refuses when it has changed', async () => {
    const path = join(vault, '.synapse', 'views', 'Mine.synapse')
    await write({ mode: 'new', kind: 'view', id: 'Mine', text: 'a' })
    expect(
      await write({ mode: 'replace', kind: 'view', id: 'Mine', previous: 'a', text: 'b' }),
    ).toEqual({ path })
    expect(await readFile(path, 'utf8')).toBe('b')
    await expect(
      write({ mode: 'replace', kind: 'view', id: 'Mine', previous: 'a', text: 'c' }),
    ).rejects.toMatchObject({ code: 'conflict' })
    expect(await readFile(path, 'utf8')).toBe('b')
  })

  it('deletes a file and leaves the others', async () => {
    await write({ mode: 'new', kind: 'report', id: 'Gone', text: 'x' })
    await write({ mode: 'new', kind: 'report', id: 'Kept', text: 'y' })
    const path = join(vault, '.synapse', 'reports', 'Gone.synapse')
    expect(await write({ mode: 'delete', kind: 'report', id: 'Gone' })).toEqual({ path })
    await expect(stat(path)).rejects.toThrow()
    expect(await readdir(join(vault, '.synapse', 'reports'))).toEqual(['Kept.synapse'])
  })

  it('refuses an id that is not one, and a kind that is not view or report', async () => {
    for (const params of [
      { mode: 'new', kind: 'view', id: '../escape', text: 'x' },
      { mode: 'new', kind: 'view', id: 'a/b', text: 'x' },
      { mode: 'new', kind: 'view', id: '1abc', text: 'x' },
      { mode: 'new', kind: 'view', id: '', text: 'x' },
      { mode: 'delete', kind: 'report', id: '../../Index' },
      { mode: 'new', kind: 'pipeline', id: 'Mine', text: 'x' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toThrow(/invalid parameters/)
    }
    expect(asked).toEqual([])
    await expect(stat(join(vault, '.synapse'))).rejects.toThrow()
  })

  it('does not leave .synapse/ through a link', async () => {
    const outside = join(dir, 'outside')
    await mkdir(outside)
    await writeFile(join(outside, 'Mine.synapse'), 'outside')
    await mkdir(join(vault, '.synapse'))
    await symlink(outside, join(vault, '.synapse', 'views'))
    await expect(
      write({ mode: 'new', kind: 'view', id: 'Other', text: 'x' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    await expect(
      write({ mode: 'replace', kind: 'view', id: 'Mine', previous: 'outside', text: 'x' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    await expect(write({ mode: 'delete', kind: 'view', id: 'Mine' })).rejects.toMatchObject({
      code: 'forbidden',
    })
    expect(await readdir(outside)).toEqual(['Mine.synapse'])
    expect(await readFile(join(outside, 'Mine.synapse'), 'utf8')).toBe('outside')
  })

  it('is refused when no vault is set up', async () => {
    context.runCli = async () => ({ code: 0, stdout: '{"settings":[]}', stderr: '' })
    await expect(write({ mode: 'new', kind: 'view', id: 'Mine', text: 'x' })).rejects.toMatchObject(
      { code: 'conflict' },
    )
  })
})

describe('reading views and reports', () => {
  const read = (path: string) => handleMessage('fs.read', { path }, context)
  const list = (path: string) => handleMessage('fs.list', { path }, context)

  it("reads the vault's views and reports, and the shipped ones of the package", async () => {
    const content = join(dir, 'package')
    for (const folder of ['skills', 'harness', 'views', 'reports']) {
      await mkdir(join(content, folder), { recursive: true })
    }
    context.environment.env.SYNAPSE_CONTENT_ROOT = content
    await writeFile(join(content, 'views', 'Shipped.synapse'), 'View Shipped')
    await writeFile(join(content, 'reports', 'Status.synapse'), 'Report Status')
    await write({ mode: 'new', kind: 'view', id: 'Mine', text: 'View Mine' })
    await write({ mode: 'new', kind: 'report', id: 'Daily', text: 'Report Daily' })

    expect(await read(join(vault, '.synapse', 'views', 'Mine.synapse'))).toEqual({
      text: 'View Mine',
    })
    expect(await read(join(vault, '.synapse', 'reports', 'Daily.synapse'))).toEqual({
      text: 'Report Daily',
    })
    expect(await read(join(content, 'views', 'Shipped.synapse'))).toEqual({ text: 'View Shipped' })
    expect(await read(join(content, 'reports', 'Status.synapse'))).toEqual({
      text: 'Report Status',
    })
    const listed = await list(join(vault, '.synapse', 'views'))
    expect(listed.entries.map((e) => e.name)).toEqual(['Mine.synapse'])
  })

  it('reads nothing else of the vault or the package', async () => {
    const content = join(dir, 'package')
    for (const folder of ['skills', 'harness', 'views']) {
      await mkdir(join(content, folder), { recursive: true })
    }
    context.environment.env.SYNAPSE_CONTENT_ROOT = content
    await writeFile(join(vault, 'Index.md'), 'private')
    await mkdir(join(vault, '.synapse', 'schema'), { recursive: true })
    await writeFile(join(vault, '.synapse', 'schema', 'x.json'), '{}')
    await writeFile(join(content, 'skills', 'SKILL.md'), 'skill')
    // A link in the views folder that leads out of it.
    await mkdir(join(vault, '.synapse', 'views'), { recursive: true })
    await symlink(join(vault, 'Index.md'), join(vault, '.synapse', 'views', 'Out.synapse'))

    for (const path of [
      join(vault, 'Index.md'),
      join(vault, '.synapse', 'schema', 'x.json'),
      join(content, 'skills', 'SKILL.md'),
      join(vault, '.synapse', 'views', 'Out.synapse'),
    ]) {
      await expect(read(path)).rejects.toMatchObject({ code: 'forbidden' })
    }
    await expect(list(vault)).rejects.toMatchObject({ code: 'forbidden' })
  })
})
