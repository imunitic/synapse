// The search of a note page: where a word is in the text the page shows.

import { opensActivitySearch } from './activity-search.ts'
import { SEARCH_LIMIT, type SearchKey } from './search.ts'

// A piece of the page's text, in the order it shows, and whether it goes on from the piece before
// in the same block. A match runs across pieces of one block, as across a bold word in a
// paragraph, but not from one block into the next.
export interface Piece {
  text: string
  continues: boolean
}

// A place in the pieces: which piece, and where in its text.
export interface Spot {
  piece: number
  offset: number
}

// A match from `start` up to, not including, `end`.
export interface PieceMatch {
  start: Spot
  end: Spot
}

// Where `query` is in the pieces, whatever its case, from the first piece to the last. Past
// SEARCH_LIMIT no more are kept.
export function findInPieces(pieces: readonly Piece[], query: string): PieceMatch[] {
  if (query === '') return []
  // The pieces as one text, a line break between blocks, which a word typed in a box never holds.
  const starts: number[] = []
  let text = ''
  for (const [i, piece] of pieces.entries()) {
    if (i > 0 && !piece.continues) text += '\n'
    starts.push(text.length)
    text += piece.text
  }
  // The piece a position is in, looked for from `from` on, since the matches come in order. The end
  // of a match is in the piece of its last character.
  const spotAt = (position: number, from: number, last: boolean): Spot => {
    const at = last ? position - 1 : position
    let piece = from
    while (piece + 1 < starts.length && starts[piece + 1]! <= at) piece++
    return { piece, offset: position - starts[piece]! }
  }
  const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu')
  const found: PieceMatch[] = []
  let from = 0
  for (const hit of text.matchAll(pattern)) {
    if (found.length >= SEARCH_LIMIT) break
    const start = spotAt(hit.index, from, false)
    found.push({ start, end: spotAt(hit.index + hit[0].length, start.piece, true) })
    from = start.piece
  }
  return found
}

// Whether a key opens the search of a note: the keys of the Activity tab's search, Cmd+F on macOS
// and Ctrl+F elsewhere.
export function opensNoteSearch(key: SearchKey, platform: string): boolean {
  return opensActivitySearch(key, platform)
}
