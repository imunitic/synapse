import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import { movedTo, openedNow } from './opened.ts'
import { keepOpened, recentlyOpened, type Memory, type Opened } from './recent.ts'

const ok = (stdout: string): CliResult => ({ code: 0, stdout, stderr: '' })
const failed: CliResult = { code: 1, stdout: '', stderr: 'no vault' }

function memoryWith(...notes: Opened[]): Memory {
  const items = new Map<string, string>()
  const memory: Memory = {
    getItem: (key) => items.get(key) ?? null,
    setItem: (key, value) => void items.set(key, value),
  }
  keepOpened(notes, memory)
  return memory
}

const SCHEMAS = JSON.stringify({
  schemas: [
    {
      id: 'meeting-note/v1',
      source: 'vault',
      path: '/v/meeting-note/v1.synapse',
      notes: 1,
      reserved: false,
      overridden: false,
      id_field: 'meeting_id',
      status: null,
      problem: null,
    },
  ],
})

// A vault with these notes, by path with their id. `answers` takes the place of what a command
// gives; `asked` has the commands that were run.
function vaultWith(
  notes: Record<string, string | null>,
  answers: Record<string, () => CliResult> = {},
): { transport: Transport; asked: string[] } {
  const asked: string[] = []
  const transport = fakeTransport({
    paths: { definitionDirs: [], recordsDir: null },
    files: {},
    cli: (_binary, args, options) => {
      const command = args[0] ?? ''
      asked.push(command)
      const answer = answers[command]
      if (answer !== undefined) return answer()
      if (command === 'vault-list') {
        return ok(
          Object.keys(notes)
            .map((path) => `${path}\n`)
            .join(''),
        )
      }
      if (command === 'vault-search') {
        const rule = JSON.parse(options?.stdin ?? '') as { or: { '==': [unknown, string] }[] }
        expect(rule.or.map((part) => part['=='][0])).toContainEqual({
          var: 'frontmatter.meeting_id',
        })
        const id = rule.or[0]?.['=='][1]
        const found = Object.keys(notes).filter((path) => notes[path] === id)
        return ok(found.map((path) => `${path}\t${id}\n`).join(''))
      }
      return ok(SCHEMAS)
    },
  })
  return { transport, asked }
}

const A: Opened = { path: 'a.md', id: 'demo-1' }
const B: Opened = { path: 'b.md', id: null }

describe('the notes opened lately, where they are now', () => {
  it('stay as they are when none has moved, and no id is looked for', async () => {
    const memory = memoryWith(A, B)
    const { transport, asked } = vaultWith({ 'a.md': 'demo-1', 'b.md': null })
    expect(await openedNow(transport, memory)).toEqual([A, B])
    expect(asked).toEqual(['vault-list'])
  })

  it('have a renamed note at its new path, which is kept and not looked for again', async () => {
    const memory = memoryWith(B, A)
    const { transport, asked } = vaultWith({ 'c/new.md': 'demo-1', 'b.md': null })
    const now = [B, { path: 'c/new.md', id: 'demo-1' }]
    expect(await openedNow(transport, memory)).toEqual(now)
    expect(recentlyOpened(12, memory)).toEqual(now)
    asked.length = 0
    expect(await openedNow(transport, memory)).toEqual(now)
    expect(asked).toEqual(['vault-list'])
  })

  it('leave out a deleted note, with an id or without', async () => {
    const other: Opened = { path: 'other.md', id: null }
    const memory = memoryWith(A, B, other)
    const { transport } = vaultWith({ 'other.md': null })
    expect(await openedNow(transport, memory)).toEqual([other])
    expect(recentlyOpened(12, memory)).toEqual([other])
  })

  it('leave out a note whose id two notes have', async () => {
    const memory = memoryWith(A)
    const { transport } = vaultWith({ 'x.md': 'demo-1', 'y.md': 'demo-1' })
    expect(await openedNow(transport, memory)).toEqual([])
    expect(recentlyOpened(12, memory)).toEqual([])
  })

  it('have a note once when its new path is there already', async () => {
    const memory = memoryWith({ path: 'new.md', id: null }, A)
    const { transport } = vaultWith({ 'new.md': 'demo-1' })
    expect(await openedNow(transport, memory)).toEqual([{ path: 'new.md', id: null }])
  })

  it.each([
    ['the list fails', { 'vault-list': () => failed }],
    ['the list is empty, as for a missing folder', { 'vault-list': () => ok('') }],
    ['the search for an id fails', { 'vault-search': () => failed }],
  ])('stay as they were kept when %s', async (_name, answers) => {
    const memory = memoryWith(A, B)
    const { transport } = vaultWith({ 'other.md': null }, answers)
    expect(await openedNow(transport, memory)).toEqual([A, B])
    expect(recentlyOpened(12, memory)).toEqual([A, B])
  })

  it('keep a note that was opened while the vault was asked', async () => {
    const memory = memoryWith(A)
    const added: Opened = { path: 'added.md', id: null }
    const { transport } = vaultWith(
      {},
      {
        'vault-list': () => {
          keepOpened([added, A], memory)
          return ok('other.md\n')
        },
      },
    )
    expect(await openedNow(transport, memory)).toEqual([added])
    expect(recentlyOpened(12, memory)).toEqual([added])
  })
})

describe('where a note opened at a path is now', () => {
  it('is the new path of a renamed note, by the id it had when it was read', async () => {
    const { transport } = vaultWith({ 'c/new.md': 'demo-1' })
    expect(await movedTo(transport, A, memoryWith())).toBe('c/new.md')
  })

  it('is still known once the home page keeps the note under its new path', async () => {
    const memory = memoryWith(A)
    const { transport } = vaultWith({ 'c/new.md': 'demo-1' })
    await openedNow(transport, memory)
    expect(await movedTo(transport, A, memory)).toBe('c/new.md')
  })

  it('is found by the id that was kept when the note was not read', async () => {
    const { transport } = vaultWith({ 'c/new.md': 'demo-1' })
    expect(await movedTo(transport, { path: 'a.md', id: null }, memoryWith(A))).toBe('c/new.md')
  })

  it('is nowhere for a deleted note, and for an id that two notes have', async () => {
    const memory = memoryWith(A)
    expect(await movedTo(vaultWith({ 'b.md': null }).transport, A, memory)).toBeNull()
    const twice = vaultWith({ 'x.md': 'demo-1', 'y.md': 'demo-1' })
    expect(await movedTo(twice.transport, A, memory)).toBeNull()
  })

  it('is not asked for a note never opened, or without an id', async () => {
    const { transport, asked } = vaultWith({ 'c/new.md': 'demo-1' })
    const memory = memoryWith(A, B)
    expect(await movedTo(transport, { path: 'never.md', id: null }, memory)).toBeNull()
    expect(await movedTo(transport, B, memory)).toBeNull()
    expect(asked).toEqual([])
  })

  it('is no new place when the note is still at its path', async () => {
    const { transport } = vaultWith({ 'a.md': 'demo-1' })
    expect(await movedTo(transport, A, memoryWith(A))).toBeNull()
  })
})
