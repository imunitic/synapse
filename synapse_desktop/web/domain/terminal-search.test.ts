import { describe, expect, it } from 'vitest'
import { matchSummary, opensTerminalSearch, SEARCH_LIMIT } from './terminal-search.ts'

const key = (held: Partial<Record<'metaKey' | 'ctrlKey' | 'shiftKey' | 'altKey', boolean>>) => ({
  key: 'f',
  metaKey: false,
  ctrlKey: false,
  shiftKey: false,
  altKey: false,
  ...held,
})

describe('opensTerminalSearch', () => {
  it('opens on Cmd+F on macOS only with no other key held', () => {
    expect(opensTerminalSearch(key({ metaKey: true }), 'MacIntel')).toBe(true)
    expect(opensTerminalSearch(key({}), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, shiftKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, altKey: true }), 'MacIntel')).toBe(false)
  })

  it('opens on Ctrl+Shift+F elsewhere, and leaves Ctrl+F to the program', () => {
    const held = { ctrlKey: true, shiftKey: true }
    expect(opensTerminalSearch({ ...key(held), key: 'F' }, 'Linux x86_64')).toBe(true)
    expect(opensTerminalSearch({ ...key(held), key: 'F' }, 'Win32')).toBe(true)
    expect(opensTerminalSearch(key({ ctrlKey: true }), 'Linux x86_64')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true }), 'Win32')).toBe(false)
    expect(opensTerminalSearch(key({ ...held, altKey: true }), 'Win32')).toBe(false)
  })

  it('opens on no other letter', () => {
    expect(opensTerminalSearch({ ...key({ metaKey: true }), key: 'g' }, 'MacIntel')).toBe(false)
  })
})

describe('matchSummary', () => {
  it('says nothing before anything is searched for', () => {
    expect(matchSummary('', -1, 0)).toBe('')
  })

  it('says which match is shown of how many', () => {
    expect(matchSummary('a', 2, 12)).toBe('3 of 12')
    expect(matchSummary('a', -1, 0)).toBe('No matches')
    expect(matchSummary('a', -1, 1)).toBe('1 match')
    expect(matchSummary('a', -1, 4)).toBe('4 matches')
  })

  it('says there may be more than it counted', () => {
    expect(matchSummary('a', 0, SEARCH_LIMIT)).toBe(`1 of ${SEARCH_LIMIT}+`)
    expect(matchSummary('a', -1, SEARCH_LIMIT)).toBe(`${SEARCH_LIMIT}+ matches`)
  })
})
