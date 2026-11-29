// The key that opens the search of a terminal.

import type { SearchKey } from './search.ts'

// Whether a key opens the search: Cmd+F on macOS and Ctrl+Shift+F elsewhere, where Ctrl+F belongs
// to the program in the terminal.
export function opensTerminalSearch(key: SearchKey, platform: string): boolean {
  if (key.key.toLowerCase() !== 'f' || key.altKey) return false
  return platform.startsWith('Mac')
    ? key.metaKey && !key.ctrlKey && !key.shiftKey
    : key.ctrlKey && key.shiftKey && !key.metaKey
}
