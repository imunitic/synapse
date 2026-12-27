import { describe, expect, it } from 'vitest'
import { buildDocs, FIRST_PAGE } from './docs.ts'
import {
  back,
  currentPlace,
  forward,
  keepPlace,
  scrolled,
  startHistory,
  visit,
} from './docs-history.ts'
import type { Memory } from './recent.ts'

const docs = buildDocs({ [FIRST_PAGE]: '# Top', 'docs/user/a.md': '# A', 'docs/user/b.md': '# B' })

function memory(): Memory {
  const kept = new Map<string, string>()
  return {
    getItem: (key) => kept.get(key) ?? null,
    setItem: (key, value) => void kept.set(key, value),
  }
}

describe('the documentation history', () => {
  const walked = visit(
    visit(scrolled(startHistory(docs, memory()), 10), 'docs/user/a.md'),
    'docs/user/b.md',
  )

  it('goes back and forward to each place where it was scrolled to', () => {
    const once = back(scrolled(walked, 30))
    expect(currentPlace(once)).toEqual({ path: 'docs/user/a.md', scroll: 0 })
    expect(currentPlace(back(once))).toEqual({ path: FIRST_PAGE, scroll: 10 })
    expect(currentPlace(forward(once))).toEqual({ path: 'docs/user/b.md', scroll: 30 })
  })

  it('stays where it is at either end', () => {
    expect(forward(walked)).toBe(walked)
    const start = back(back(walked))
    expect(back(start)).toBe(start)
  })

  it('drops the places forward of it when it goes on to a page', () => {
    const state = visit(back(back(walked)), 'docs/user/b.md')
    expect(state.places.map((p) => p.path)).toEqual([FIRST_PAGE, 'docs/user/b.md'])
    expect(forward(state)).toBe(state)
  })

  it('starts where it was left', () => {
    const kept = memory()
    keepPlace(scrolled(walked, 42), kept)
    expect(startHistory(docs, kept)).toEqual({
      places: [{ path: 'docs/user/b.md', scroll: 42 }],
      at: 0,
    })
  })

  it('starts at the first page when the kept one is gone or unreadable', () => {
    const first = { places: [{ path: FIRST_PAGE, scroll: 0 }], at: 0 }
    const gone = memory()
    keepPlace({ places: [{ path: 'docs/user/gone.md', scroll: 42 }], at: 0 }, gone)
    expect(startHistory(docs, gone)).toEqual(first)
    expect(startHistory(docs, { getItem: () => '{', setItem: () => undefined })).toEqual(first)
    expect(startHistory(docs, null)).toEqual(first)
  })
})
