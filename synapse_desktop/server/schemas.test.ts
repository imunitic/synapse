import { mkdir, mkdtemp, readFile, readdir, rm, stat, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { handleMessage, type Context } from './calls.ts'
import type { CliRun } from './cli.ts'
import { createNoteRuns } from './note-runs.ts'

let dir: string
let vault: string
let asked: CliRun[]
let context: Context

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-schemas-'))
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

const write = (params: unknown) => handleMessage('schema.write', params, context)

// A schema file of the vault with its text, as `synapse schema new` leaves it.
async function schemaFile(id: string, text: string): Promise<string> {
  const path = join(vault, '.synapse', 'schema', `${id}.synapse`)
  await mkdir(dirname(path), { recursive: true })
  await writeFile(path, text)
  return path
}

describe('schema.write', () => {
  it('replaces the text when the file is as it was read, and refuses when it has changed', async () => {
    const path = await schemaFile('meeting-note/v1', 'a')
    expect(
      await write({ mode: 'replace', id: 'meeting-note/v1', previous: 'a', text: 'b' }),
    ).toEqual({ path })
    expect(await readFile(path, 'utf8')).toBe('b')
    expect(asked[0]?.args).toEqual(['config', 'list', '--format', 'json'])
    await expect(
      write({ mode: 'replace', id: 'meeting-note/v1', previous: 'a', text: 'c' }),
    ).rejects.toMatchObject({ code: 'conflict' })
    expect(await readFile(path, 'utf8')).toBe('b')
  })

  it('never makes a new schema', async () => {
    await expect(
      write({ mode: 'replace', id: 'meeting-note/v1', previous: '', text: 'x' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    await expect(write({ mode: 'new', id: 'meeting-note/v1', text: 'x' })).rejects.toThrow(
      /invalid parameters/,
    )
    await expect(stat(join(vault, '.synapse'))).rejects.toThrow()
  })

  it('deletes a file and leaves the others', async () => {
    const path = await schemaFile('meeting-note/v1', 'x')
    await schemaFile('meeting-note/v2', 'y')
    expect(await write({ mode: 'delete', id: 'meeting-note/v1' })).toEqual({ path })
    await expect(stat(path)).rejects.toThrow()
    expect(await readdir(join(vault, '.synapse', 'schema', 'meeting-note'))).toEqual(['v2.synapse'])
  })

  it('refuses an id that is not one', async () => {
    for (const params of [
      { mode: 'replace', id: '../escape/v1', previous: 'a', text: 'x' },
      { mode: 'replace', id: 'meeting-note', previous: 'a', text: 'x' },
      { mode: 'replace', id: 'meeting-note/', previous: 'a', text: 'x' },
      { mode: 'replace', id: '/meeting-note/v1', previous: 'a', text: 'x' },
      { mode: 'replace', id: 'meeting note/v1', previous: 'a', text: 'x' },
      { mode: 'replace', id: '', previous: 'a', text: 'x' },
      { mode: 'delete', id: '../../Index' },
      { mode: 'delete', id: 'a/../../b' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toThrow(/invalid parameters/)
    }
    expect(asked).toEqual([])
  })

  it('refuses the ids of the shipped schemas, even when the vault has such a file', async () => {
    for (const id of ['vault-note/v1', 'vault-design-note/v1', 'vault-task-note/v2']) {
      const path = await schemaFile(id, 'mine')
      await expect(
        write({ mode: 'replace', id, previous: 'mine', text: 'x' }),
        id,
      ).rejects.toMatchObject({ code: 'forbidden' })
      await expect(write({ mode: 'delete', id }), id).rejects.toMatchObject({ code: 'forbidden' })
      expect(await readFile(path, 'utf8')).toBe('mine')
    }
  })

  it('does not leave .synapse/schema/ through a link', async () => {
    const outside = join(dir, 'outside')
    await mkdir(join(outside, 'meeting-note'), { recursive: true })
    await writeFile(join(outside, 'meeting-note', 'v1.synapse'), 'outside')
    // The kind's folder is a link out of the vault.
    await mkdir(join(vault, '.synapse', 'schema'), { recursive: true })
    await symlink(join(outside, 'meeting-note'), join(vault, '.synapse', 'schema', 'meeting-note'))
    // The schema folder itself is a link to another folder of `.synapse/`.
    await mkdir(join(vault, '.synapse', 'views', 'other'), { recursive: true })
    await writeFile(join(vault, '.synapse', 'views', 'other', 'v1.synapse'), 'a view')
    await symlink(
      join(vault, '.synapse', 'views', 'other'),
      join(vault, '.synapse', 'schema', 'other'),
    )
    for (const params of [
      { mode: 'replace', id: 'meeting-note/v1', previous: 'outside', text: 'x' },
      { mode: 'delete', id: 'meeting-note/v1' },
      { mode: 'replace', id: 'other/v1', previous: 'a view', text: 'x' },
      { mode: 'delete', id: 'other/v1' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toMatchObject({
        code: 'forbidden',
      })
    }
    expect(await readFile(join(outside, 'meeting-note', 'v1.synapse'), 'utf8')).toBe('outside')
    expect(await readFile(join(vault, '.synapse', 'views', 'other', 'v1.synapse'), 'utf8')).toBe(
      'a view',
    )
  })

  it('refuses to create a schema; only an override is created', async () => {
    for (const params of [
      { mode: 'create', id: 'meeting-note/v1', text: 'x' },
      { mode: 'create', target: 'schema', id: 'meeting-note/v1', text: 'x' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toThrow(/invalid parameters/)
    }
    await expect(stat(join(vault, '.synapse'))).rejects.toThrow()
  })
})

describe('schema.write of an override', () => {
  it('creates, replaces and deletes the override of a shipped schema', async () => {
    const path = join(vault, '.synapse', 'schema-overrides', 'vault-task-note', 'v1.synapse')
    expect(
      await write({ mode: 'create', target: 'override', id: 'vault-task-note/v1', text: 'a' }),
    ).toEqual({ path })
    expect(await readFile(path, 'utf8')).toBe('a')
    await expect(
      write({ mode: 'create', target: 'override', id: 'vault-task-note/v1', text: 'b' }),
    ).rejects.toMatchObject({ code: 'conflict' })
    expect(
      await write({
        mode: 'replace',
        target: 'override',
        id: 'vault-task-note/v1',
        previous: 'a',
        text: 'b',
      }),
    ).toEqual({ path })
    expect(await readFile(path, 'utf8')).toBe('b')
    await expect(
      write({
        mode: 'replace',
        target: 'override',
        id: 'vault-task-note/v1',
        previous: 'a',
        text: 'c',
      }),
    ).rejects.toMatchObject({ code: 'conflict' })
    expect(await readFile(path, 'utf8')).toBe('b')
    expect(await write({ mode: 'delete', target: 'override', id: 'vault-task-note/v1' })).toEqual({
      path,
    })
    await expect(stat(path)).rejects.toThrow()
  })

  it('leaves a schema of the same id alone', async () => {
    const schema = await schemaFile('meeting-note/v1', 'mine')
    await expect(
      write({ mode: 'create', target: 'override', id: 'meeting-note/v1', text: 'x' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    await expect(
      write({ mode: 'delete', target: 'override', id: 'meeting-note/v1' }),
    ).rejects.toMatchObject({ code: 'forbidden' })
    expect(await readFile(schema, 'utf8')).toBe('mine')
    await expect(stat(join(vault, '.synapse', 'schema-overrides'))).rejects.toThrow()
  })

  it('refuses an id that is not one', async () => {
    for (const params of [
      { mode: 'create', target: 'override', id: '../vault-note/v1', text: 'x' },
      { mode: 'create', target: 'override', id: 'vault-note', text: 'x' },
      { mode: 'delete', target: 'override', id: 'vault-note/../../b' },
      { mode: 'delete', target: 'other', id: 'vault-note/v1' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toThrow(/invalid parameters/)
    }
    expect(asked).toEqual([])
  })

  it('does not leave .synapse/schema-overrides/ through a link', async () => {
    const outside = join(dir, 'outside')
    await mkdir(join(outside, 'vault-note'), { recursive: true })
    await writeFile(join(outside, 'vault-note', 'v1.synapse'), 'outside')
    await mkdir(join(vault, '.synapse', 'schema-overrides'), { recursive: true })
    await symlink(
      join(outside, 'vault-note'),
      join(vault, '.synapse', 'schema-overrides', 'vault-note'),
    )
    for (const params of [
      { mode: 'create', target: 'override', id: 'vault-note/v2', text: 'x' },
      { mode: 'replace', target: 'override', id: 'vault-note/v1', previous: 'outside', text: 'x' },
      { mode: 'delete', target: 'override', id: 'vault-note/v1' },
    ]) {
      await expect(write(params), JSON.stringify(params)).rejects.toMatchObject({
        code: 'forbidden',
      })
    }
    expect(await readdir(join(outside, 'vault-note'))).toEqual(['v1.synapse'])
    expect(await readFile(join(outside, 'vault-note', 'v1.synapse'), 'utf8')).toBe('outside')
  })
})

describe('schema.write without a vault', () => {
  it('is refused when no vault is set up', async () => {
    context.runCli = async () => ({ code: 0, stdout: '{"settings":[]}', stderr: '' })
    await expect(write({ mode: 'delete', id: 'meeting-note/v1' })).rejects.toMatchObject({
      code: 'conflict',
    })
  })
})
