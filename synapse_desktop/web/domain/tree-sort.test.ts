import { describe, expect, it } from 'vitest'
import { DEFAULT_TREE_SORT, readTreeSort, writeTreeSort } from './tree-sort.ts'

describe('the sort of the tree', () => {
  function storage() {
    const held = new Map<string, string>()
    return {
      held,
      getItem: (key: string) => held.get(key) ?? null,
      setItem: (key: string, value: string) => void held.set(key, value),
    }
  }

  const broken = {
    getItem: () => {
      throw new Error('no storage')
    },
    setItem: () => {
      throw new Error('no storage')
    },
  }

  it('is newest first while nothing is kept', () => {
    expect(readTreeSort(storage())).toEqual({ key: 'updated', descending: true })
    expect(DEFAULT_TREE_SORT).toEqual({ key: 'updated', descending: true })
  })

  it('reads back what was written', () => {
    const s = storage()
    writeTreeSort(s, { key: 'name', descending: false })
    expect(readTreeSort(s)).toEqual({ key: 'name', descending: false })
    writeTreeSort(s, { key: 'updated', descending: false })
    expect(readTreeSort(s)).toEqual({ key: 'updated', descending: false })
  })

  it('is the default when what is kept cannot be read', () => {
    const s = storage()
    s.held.set('synapse-desktop.tree-sort', 'size:desc')
    expect(readTreeSort(s)).toEqual(DEFAULT_TREE_SORT)
    expect(readTreeSort(broken)).toEqual(DEFAULT_TREE_SORT)
  })

  it('writes nothing and throws nothing without storage', () => {
    expect(() => writeTreeSort(broken, { key: 'name', descending: true })).not.toThrow()
  })
})
