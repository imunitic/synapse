import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import { movedTo } from './opened.ts'
import { keepOpened, type Memory, type Opened } from './recent.ts'

const ok = (stdout: string): CliResult => ({ code: 0, stdout, stderr: '' })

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

// A vault with these notes, by path with their id. `asked` has the commands that were run.
function vaultWith(notes: Record<string, string | null>): {
  transport: Transport
  asked: string[]
} {
  const asked: string[] = []
  const transport = fakeTransport({
    paths: { definitionDirs: [], recordsDir: null },
    files: {},
    cli: (_binary, args, options) => {
      const command = args[0] ?? ''
      asked.push(command)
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

describe('where a note opened at a path is now', () => {
  it('is the new path of a renamed note, by the id it had when it was read', async () => {
    const { transport } = vaultWith({ 'c/new.md': 'demo-1' })
    expect(await movedTo(transport, A, memoryWith())).toBe('c/new.md')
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
