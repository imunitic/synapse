import { describe, expect, it } from 'vitest'
import {
  defaultHomeLayout,
  insertionInList,
  moveByKey,
  moveCard,
  placeInSection,
  sectionOf,
  shownLayout,
} from './home-layout.ts'

// Two wide cards and two in each column, to move around.
const sixCards = {
  wide: ['status', 'board'],
  left: ['designs', 'reviews'],
  right: ['tasks-open', 'nightly'],
}

describe('shownLayout', () => {
  it('shows the cards the layout does not name at the end of the right column, in their Settings order', () => {
    expect(shownLayout(defaultHomeLayout, ['open-prs', 'status', 'nightly'])).toEqual({
      wide: ['status'],
      left: [],
      right: ['open-prs', 'nightly'],
    })
  })

  it('drops ids that no longer exist and appends new cards', () => {
    const layout = {
      wide: ['removed', 'status'],
      left: ['open-prs', 'gone', 'designs'],
      right: ['from-a-newer-version', 'reviews'],
    }
    expect(shownLayout(layout, ['fresh', 'open-prs', 'designs', 'reviews', 'status'])).toEqual({
      wide: ['status'],
      left: ['open-prs', 'designs'],
      right: ['reviews', 'fresh'],
    })
  })

  it('a wide card stays in the wide section and a card no list names goes to the right column', () => {
    const layout = { wide: ['status'], left: ['designs'], right: [] }
    expect(shownLayout(layout, ['designs', 'fresh', 'status'])).toEqual({
      wide: ['status'],
      left: ['designs'],
      right: ['fresh'],
    })
  })
})

describe('moveCard', () => {
  it('moves a card within its column and to the other one', () => {
    expect(moveCard(sixCards, 'nightly', 'right', 0)).toEqual({
      ...sixCards,
      right: ['nightly', 'tasks-open'],
    })
    expect(moveCard(sixCards, 'tasks-open', 'left', 0)).toEqual({
      ...sixCards,
      left: ['tasks-open', 'designs', 'reviews'],
      right: ['nightly'],
    })
    expect(moveCard(sixCards, 'designs', 'right', 99)).toEqual({
      ...sixCards,
      left: ['reviews'],
      right: ['tasks-open', 'nightly', 'designs'],
    })
  })

  it('moves a card into the wide section and out of it', () => {
    expect(moveCard(sixCards, 'reviews', 'wide', 1)).toEqual({
      wide: ['status', 'reviews', 'board'],
      left: ['designs'],
      right: ['tasks-open', 'nightly'],
    })
    expect(moveCard(sixCards, 'status', 'right', 1)).toEqual({
      wide: ['board'],
      left: ['designs', 'reviews'],
      right: ['tasks-open', 'status', 'nightly'],
    })
    expect(moveCard({ wide: [], left: ['designs'], right: [] }, 'designs', 'wide', 0)).toEqual({
      wide: ['designs'],
      left: [],
      right: [],
    })
  })
})

describe('moveByKey', () => {
  it('moves by arrow keys on a wide window and stops at the ends', () => {
    expect(moveByKey(sixCards, 'nightly', 'ArrowUp', false)).toEqual({
      ...sixCards,
      right: ['nightly', 'tasks-open'],
    })
    expect(moveByKey(sixCards, 'designs', 'ArrowDown', false)).toEqual({
      ...sixCards,
      left: ['reviews', 'designs'],
    })
    expect(moveByKey(sixCards, 'status', 'ArrowDown', false)).toEqual({
      ...sixCards,
      wide: ['board', 'status'],
    })
    expect(moveByKey(sixCards, 'status', 'ArrowUp', false)).toBeNull()
    expect(moveByKey(sixCards, 'reviews', 'ArrowDown', false)).toBeNull()
    expect(moveByKey(sixCards, 'nightly', 'ArrowDown', false)).toBeNull()
    expect(moveByKey(sixCards, 'reviews', 'ArrowRight', false)).toEqual({
      ...sixCards,
      left: ['designs'],
      right: ['tasks-open', 'reviews', 'nightly'],
    })
    expect(moveByKey(sixCards, 'nightly', 'ArrowLeft', false)).toEqual({
      ...sixCards,
      left: ['designs', 'nightly', 'reviews'],
      right: ['tasks-open'],
    })
    expect(moveByKey(sixCards, 'tasks-open', 'ArrowRight', false)).toBeNull()
    expect(moveByKey(sixCards, 'reviews', 'ArrowLeft', false)).toBeNull()
    expect(moveByKey(sixCards, 'unknown', 'ArrowUp', false)).toBeNull()
  })

  it('moves by key from the top of a column to the end of the wide section, and from its end to the top of the left column', () => {
    expect(moveByKey(sixCards, 'tasks-open', 'ArrowUp', false)).toEqual({
      wide: ['status', 'board', 'tasks-open'],
      left: ['designs', 'reviews'],
      right: ['nightly'],
    })
    for (const oneColumn of [false, true]) {
      expect(moveByKey(sixCards, 'designs', 'ArrowUp', oneColumn)).toEqual({
        wide: ['status', 'board', 'designs'],
        left: ['reviews'],
        right: ['tasks-open', 'nightly'],
      })
      expect(moveByKey(sixCards, 'board', 'ArrowDown', oneColumn)).toEqual({
        wide: ['status'],
        left: ['board', 'designs', 'reviews'],
        right: ['tasks-open', 'nightly'],
      })
    }
  })

  it('does nothing on left and right for a wide card', () => {
    for (const oneColumn of [false, true]) {
      expect(moveByKey(sixCards, 'board', 'ArrowLeft', oneColumn)).toBeNull()
      expect(moveByKey(sixCards, 'board', 'ArrowRight', oneColumn)).toBeNull()
    }
  })

  it('moves across the boundary on one column and ignores left and right there', () => {
    expect(moveByKey(sixCards, 'reviews', 'ArrowDown', true)).toEqual({
      ...sixCards,
      left: ['designs'],
      right: ['reviews', 'tasks-open', 'nightly'],
    })
    expect(moveByKey(sixCards, 'tasks-open', 'ArrowUp', true)).toEqual({
      ...sixCards,
      left: ['designs', 'reviews', 'tasks-open'],
      right: ['nightly'],
    })
    expect(moveByKey(sixCards, 'status', 'ArrowUp', true)).toBeNull()
    expect(moveByKey(sixCards, 'nightly', 'ArrowDown', true)).toBeNull()
    expect(moveByKey(sixCards, 'reviews', 'ArrowRight', true)).toBeNull()
    expect(moveByKey(sixCards, 'tasks-open', 'ArrowLeft', true)).toBeNull()
  })
})

describe('sectionOf and placeInSection', () => {
  it('puts a card in the other section at its end and leaves it alone in its own', () => {
    expect(sectionOf(sixCards, 'board')).toBe('wide')
    expect(sectionOf(sixCards, 'designs')).toBe('columns')
    expect(sectionOf(sixCards, 'nightly')).toBe('columns')
    expect(sectionOf(sixCards, 'unknown')).toBe('columns')

    expect(placeInSection(sixCards, 'status', 'wide')).toBe(sixCards)
    expect(placeInSection(sixCards, 'designs', 'columns')).toBe(sixCards)
    expect(placeInSection(sixCards, 'designs', 'wide')).toEqual({
      wide: ['status', 'board', 'designs'],
      left: ['reviews'],
      right: ['tasks-open', 'nightly'],
    })
    expect(placeInSection(sixCards, 'status', 'columns')).toEqual({
      wide: ['board'],
      left: ['designs', 'reviews'],
      right: ['tasks-open', 'nightly', 'status'],
    })
  })
})

describe('insertionInList', () => {
  it('finds the drop index from the vertical middles of the cards', () => {
    const spans = [
      { top: 0, height: 100 },
      { top: 110, height: 40 },
      { top: 160, height: 200 },
    ]
    expect(insertionInList(spans, 10)).toBe(0)
    expect(insertionInList(spans, 60)).toBe(1)
    expect(insertionInList(spans, 140)).toBe(2)
    expect(insertionInList(spans, 300)).toBe(3)
    expect(insertionInList([], 50)).toBe(0)
  })
})
