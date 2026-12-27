// Whether documentation pages show at the full width: one choice for all of them, kept in the
// browser. When the browser keeps nothing, pages are at reading width.

import type { Memory } from './recent.ts'

const KEY = 'synapse-desktop.docs-wide'

function storage(): Memory | null {
  try {
    return globalThis.localStorage
  } catch {
    return null
  }
}

// Whether documentation pages are shown at the full width.
export function isDocsWide(memory: Memory | null = storage()): boolean {
  try {
    return memory?.getItem(KEY) === '1'
  } catch {
    return false
  }
}

// Keeps whether documentation pages are wide.
export function setDocsWide(wide: boolean, memory: Memory | null = storage()): void {
  try {
    memory?.setItem(KEY, wide ? '1' : '0')
  } catch {
    // The choice lasts only as long as the page shows it.
  }
}
