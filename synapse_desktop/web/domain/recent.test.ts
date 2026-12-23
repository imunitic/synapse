import { describe, expect, it } from 'vitest'
import { keepOpened, recentlyOpened, recordOpened, type Memory, type Opened } from './recent.ts'

function memory(): Memory & { items: Map<string, string> } {
  const items = new Map<string, string>()
  return {
    items,
    getItem: (key) => items.get(key) ?? null,
    setItem: (key, value) => void items.set(key, value),
  }
}

const KEY = 'synapse-desktop.recent-notes'

function plain(...paths: string[]): Opened[] {
  return paths.map((path) => ({ path, id: null }))
}

describe('the notes opened lately', () => {
  it('are newest first, each once, and no more than are kept', () => {
    const m = memory()
    for (const path of ['a.md', 'b.md', 'c.md', 'a.md']) recordOpened({ path, id: null }, m)
    expect(recentlyOpened(10, m)).toEqual(plain('a.md', 'c.md', 'b.md'))
    for (let i = 0; i < 30; i++) recordOpened({ path: `n${i}.md`, id: `demo-${i}` }, m)
    expect(recentlyOpened(100, m)).toHaveLength(12)
    expect(recentlyOpened(3, m)).toEqual([
      { path: 'n29.md', id: 'demo-29' },
      { path: 'n28.md', id: 'demo-28' },
      { path: 'n27.md', id: 'demo-27' },
    ])
  })

  it('are none when nothing was kept, or what was kept is not a list of paths', () => {
    expect(recentlyOpened(5, memory())).toEqual([])
    const bad = memory()
    bad.setItem(KEY, '{"not":"a list"}')
    expect(recentlyOpened(5, bad)).toEqual([])
    bad.setItem(KEY, 'not json')
    expect(recentlyOpened(5, bad)).toEqual([])
  })

  it('are read from the plain paths an earlier version kept', () => {
    const m = memory()
    m.setItem(KEY, '["a.md", "b.md"]')
    expect(recentlyOpened(5, m)).toEqual(plain('a.md', 'b.md'))
    recordOpened({ path: 'b.md', id: 'demo-2' }, m)
    expect(recentlyOpened(5, m)).toEqual([{ path: 'b.md', id: 'demo-2' }, ...plain('a.md')])
  })

  it('leave out the parts of what was kept that are no note', () => {
    const m = memory()
    m.setItem(
      KEY,
      '["a.md", 3, null, {"path":"b.md","id":"demo-2"}, {"id":"demo-3"}, {"path":4}, {"path":"c.md","id":5}]',
    )
    expect(recentlyOpened(9, m)).toEqual([
      { path: 'a.md', id: null },
      { path: 'b.md', id: 'demo-2' },
      { path: 'c.md', id: null },
    ])
  })

  it('have a note once when it is opened under a new path', () => {
    const m = memory()
    recordOpened({ path: 'old.md', id: 'demo-1' }, m)
    recordOpened({ path: 'other.md', id: null }, m)
    recordOpened({ path: 'new.md', id: 'demo-1' }, m)
    expect(recentlyOpened(5, m)).toEqual([
      { path: 'new.md', id: 'demo-1' },
      { path: 'other.md', id: null },
    ])
  })

  it('are replaced by the ones given to keep, no more than are kept', () => {
    const m = memory()
    recordOpened({ path: 'a.md', id: null }, m)
    keepOpened(plain('b.md', 'c.md'), m)
    expect(recentlyOpened(5, m)).toEqual(plain('b.md', 'c.md'))
    keepOpened(plain(...Array.from({ length: 30 }, (_, i) => `n${i}.md`)), m)
    expect(recentlyOpened(100, m)).toHaveLength(12)
  })

  it('are left alone when the browser keeps nothing, or fails', () => {
    expect(recentlyOpened(5, null)).toEqual([])
    expect(() => recordOpened({ path: 'a.md', id: null }, null)).not.toThrow()
    const failing: Memory = {
      getItem: () => null,
      setItem: () => {
        throw new Error('full')
      },
    }
    expect(() => recordOpened({ path: 'a.md', id: null }, failing)).not.toThrow()
  })
})
