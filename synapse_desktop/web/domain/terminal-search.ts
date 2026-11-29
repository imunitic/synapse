// The search of a terminal: the key that opens it and what it says about the matches.

// The most matches the search marks and counts.
export const SEARCH_LIMIT = 1000

// Whether a key opens the search: Cmd+F on macOS and Ctrl+Shift+F elsewhere, where Ctrl+F belongs
// to the program in the terminal.
export function opensTerminalSearch(
  key: { key: string; metaKey: boolean; ctrlKey: boolean; shiftKey: boolean; altKey: boolean },
  platform: string,
): boolean {
  if (key.key.toLowerCase() !== 'f' || key.altKey) return false
  return platform.startsWith('Mac')
    ? key.metaKey && !key.ctrlKey && !key.shiftKey
    : key.ctrlKey && key.shiftKey && !key.metaKey
}

// What is said about the matches of `query`: which of them is shown, counted from the oldest, and
// how many there are. `index` is -1 when the one shown is not among those counted.
export function matchSummary(query: string, index: number, count: number): string {
  if (query === '') return ''
  if (count === 0) return 'No matches'
  const total = count >= SEARCH_LIMIT ? `${SEARCH_LIMIT}+` : String(count)
  if (index >= 0) return `${index + 1} of ${total}`
  return total === '1' ? '1 match' : `${total} matches`
}
