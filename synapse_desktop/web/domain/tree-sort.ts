// How the Vault panel sorts the notes of its tree, kept in the browser. A choice that cannot be
// read, or none, is the default: newest first.

import type { TreeSort } from './notes.ts'

const KEY = 'synapse-desktop.tree-sort'

export const DEFAULT_TREE_SORT: TreeSort = { key: 'updated', descending: true }

// The order last chosen for the vault tree, else the default.
export function readTreeSort(storage: Pick<Storage, 'getItem'>): TreeSort {
  try {
    const [key, direction] = (storage.getItem(KEY) ?? '').split(':')
    if ((key === 'name' || key === 'updated') && (direction === 'asc' || direction === 'desc')) {
      return { key, descending: direction === 'desc' }
    }
    return DEFAULT_TREE_SORT
  } catch {
    return DEFAULT_TREE_SORT
  }
}

// Keeps the order.
export function writeTreeSort(storage: Pick<Storage, 'setItem'>, sort: TreeSort): void {
  try {
    storage.setItem(KEY, `${sort.key}:${sort.descending ? 'desc' : 'asc'}`)
  } catch {
    // The choice is only a convenience.
  }
}
