// What a search says about its matches, wherever it looks.

// The most matches a search marks and counts.
export const SEARCH_LIMIT = 1000

// A key press, as far as a search looks at it.
export interface SearchKey {
  key: string
  metaKey: boolean
  ctrlKey: boolean
  shiftKey: boolean
  altKey: boolean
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
