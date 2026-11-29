import { describe, expect, it } from 'vitest'
import { matchSummary, SEARCH_LIMIT } from './search.ts'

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
