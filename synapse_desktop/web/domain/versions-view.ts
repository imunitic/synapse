// How the two versions of a changed file were last shown, kept in the browser so that the next file
// opens that way too. What the browser keeps is only a convenience: when it cannot be read or
// written the versions show side by side.

import type { Memory } from './recent.ts'

// How two versions of a file are laid out.
export type VersionsView = 'side-by-side' | 'unified'

const KEY = 'synapse-desktop.versions-view'

function storage(): Memory | null {
  try {
    return globalThis.localStorage
  } catch {
    return null
  }
}

// The layout last chosen.
export function versionsView(memory: Memory | null = storage()): VersionsView {
  try {
    return memory?.getItem(KEY) === 'unified' ? 'unified' : 'side-by-side'
  } catch {
    return 'side-by-side'
  }
}

// Keeps the chosen layout.
export function rememberVersionsView(view: VersionsView, memory: Memory | null = storage()): void {
  try {
    memory?.setItem(KEY, view)
  } catch {
    // Nothing is kept, and nothing else is the worse for it.
  }
}
