import { describe, expect, it } from 'vitest'
import { findInPieces, opensNoteSearch } from './note-search.ts'
import { SEARCH_LIMIT } from './search.ts'

const piece = (text: string, continues = true) => ({ text, continues })

describe('findInPieces', () => {
  it('finds nothing for no word', () => {
    expect(findInPieces([piece('text')], '')).toEqual([])
  })

  it('finds a word whatever its case, in order', () => {
    expect(findInPieces([piece('Note and note')], 'NOTE')).toEqual([
      { start: { piece: 0, offset: 0 }, end: { piece: 0, offset: 4 } },
      { start: { piece: 0, offset: 9 }, end: { piece: 0, offset: 13 } },
    ])
  })

  it('finds a word across the pieces of one block', () => {
    expect(findInPieces([piece('a bo'), piece('ld word')], 'bold')).toEqual([
      { start: { piece: 0, offset: 2 }, end: { piece: 1, offset: 2 } },
    ])
  })

  it('ends a match at the end of its last piece, not at the start of the next', () => {
    expect(findInPieces([piece('word'), piece('next')], 'word')).toEqual([
      { start: { piece: 0, offset: 0 }, end: { piece: 0, offset: 4 } },
    ])
  })

  it('does not run a match from one block into the next', () => {
    expect(findInPieces([piece('end'), piece('start', false)], 'endstart')).toEqual([])
    expect(findInPieces([piece('one'), piece('two', false)], 'two')).toEqual([
      { start: { piece: 1, offset: 0 }, end: { piece: 1, offset: 3 } },
    ])
  })

  it('takes the word as text, not as a pattern', () => {
    expect(findInPieces([piece('a.b axb')], 'a.b')).toHaveLength(1)
  })

  it('keeps no more than the limit', () => {
    expect(findInPieces([piece('a'.repeat(SEARCH_LIMIT + 5))], 'a')).toHaveLength(SEARCH_LIMIT)
  })
})

describe('opensNoteSearch', () => {
  const key = (over: Partial<Parameters<typeof opensNoteSearch>[0]>) => ({
    key: 'f',
    metaKey: false,
    ctrlKey: false,
    shiftKey: false,
    altKey: false,
    ...over,
  })

  it('opens on Cmd+F on macOS and Ctrl+F elsewhere', () => {
    expect(opensNoteSearch(key({ metaKey: true }), 'MacIntel')).toBe(true)
    expect(opensNoteSearch(key({ ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensNoteSearch(key({ ctrlKey: true }), 'Win32')).toBe(true)
    expect(opensNoteSearch(key({ ctrlKey: true, shiftKey: true }), 'Linux x86_64')).toBe(false)
  })
})
