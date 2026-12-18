import { describe, expect, it } from 'vitest'
import {
  defaultHomeLayout,
  insertionInColumn,
  moveByKey,
  moveCard,
  shownLayout,
} from './home-layout.ts'
import { vaultViewCards } from '../../shared/calls.ts'

const viewCardIds = vaultViewCards.map((card) => card.id)

// Four cards in two columns, to move around.
const fourCards = {
  left: ['needs-attention', 'continue'],
  right: ['tasks-open', 'pipelines'],
}

describe('shownLayout', () => {
  it('a config without a layout shows the cards as before, pipeline cards at the end of the right column in their Settings order', () => {
    expect(shownLayout(defaultHomeLayout, [...viewCardIds, 'open-prs', 'nightly'])).toEqual({
      left: ['needs-attention', 'continue'],
      right: [...viewCardIds, 'pipelines', 'open-prs', 'nightly'],
    })
  })

  it('drops ids that no longer exist and appends new pipeline cards', () => {
    const layout = {
      left: ['open-prs', 'gone', 'needs-attention'],
      right: ['vault', 'from-a-newer-version', 'continue'],
    }
    // The Vault card is gone, so a layout that still names it shows without it.
    expect(shownLayout(layout, ['open-prs', 'fresh'])).toEqual({
      left: ['open-prs', 'needs-attention'],
      right: ['continue', 'pipelines', 'fresh'],
    })
  })

  it('a stored layout with the code graph card of an older version shows without it', () => {
    const stored = {
      left: ['needs-attention', 'continue'],
      right: [...viewCardIds, 'pipelines', 'code-graph'],
    }
    expect(shownLayout(stored, viewCardIds)).toEqual(defaultHomeLayout)
  })
})

describe('moveCard', () => {
  it('moves a card within its column and to the other one', () => {
    expect(moveCard(fourCards, 'pipelines', 'right', 0)).toEqual({
      left: ['needs-attention', 'continue'],
      right: ['pipelines', 'tasks-open'],
    })
    expect(moveCard(fourCards, 'tasks-open', 'left', 0)).toEqual({
      left: ['tasks-open', 'needs-attention', 'continue'],
      right: ['pipelines'],
    })
    expect(moveCard(fourCards, 'needs-attention', 'right', 99)).toEqual({
      left: ['continue'],
      right: ['tasks-open', 'pipelines', 'needs-attention'],
    })
  })
})

describe('moveByKey', () => {
  it('moves by arrow keys on a wide grid and stops at the ends', () => {
    expect(moveByKey(fourCards, 'pipelines', 'ArrowUp', false)).toEqual({
      left: ['needs-attention', 'continue'],
      right: ['pipelines', 'tasks-open'],
    })
    expect(moveByKey(fourCards, 'needs-attention', 'ArrowDown', false)).toEqual({
      left: ['continue', 'needs-attention'],
      right: ['tasks-open', 'pipelines'],
    })
    expect(moveByKey(fourCards, 'tasks-open', 'ArrowUp', false)).toBeNull()
    expect(moveByKey(fourCards, 'continue', 'ArrowDown', false)).toBeNull()
    expect(moveByKey(fourCards, 'continue', 'ArrowRight', false)).toEqual({
      left: ['needs-attention'],
      right: ['tasks-open', 'continue', 'pipelines'],
    })
    expect(moveByKey(fourCards, 'pipelines', 'ArrowLeft', false)).toEqual({
      left: ['needs-attention', 'pipelines', 'continue'],
      right: ['tasks-open'],
    })
    expect(moveByKey(fourCards, 'tasks-open', 'ArrowRight', false)).toBeNull()
    expect(moveByKey(fourCards, 'continue', 'ArrowLeft', false)).toBeNull()
    expect(moveByKey(fourCards, 'unknown', 'ArrowUp', false)).toBeNull()
  })

  it('moves across the boundary on one column and ignores left and right there', () => {
    expect(moveByKey(fourCards, 'continue', 'ArrowDown', true)).toEqual({
      left: ['needs-attention'],
      right: ['continue', 'tasks-open', 'pipelines'],
    })
    expect(moveByKey(fourCards, 'tasks-open', 'ArrowUp', true)).toEqual({
      left: ['needs-attention', 'continue', 'tasks-open'],
      right: ['pipelines'],
    })
    expect(moveByKey(fourCards, 'needs-attention', 'ArrowUp', true)).toBeNull()
    expect(moveByKey(fourCards, 'pipelines', 'ArrowDown', true)).toBeNull()
    expect(moveByKey(fourCards, 'continue', 'ArrowRight', true)).toBeNull()
    expect(moveByKey(fourCards, 'tasks-open', 'ArrowLeft', true)).toBeNull()
  })
})

describe('insertionInColumn', () => {
  it('finds the drop index from the vertical middles of the cards', () => {
    const spans = [
      { top: 0, height: 100 },
      { top: 110, height: 40 },
      { top: 160, height: 200 },
    ]
    expect(insertionInColumn(spans, 10)).toBe(0)
    expect(insertionInColumn(spans, 60)).toBe(1)
    expect(insertionInColumn(spans, 140)).toBe(2)
    expect(insertionInColumn(spans, 300)).toBe(3)
    expect(insertionInColumn([], 50)).toBe(0)
  })
})
