import { describe, expect, it } from 'vitest'
import {
  defaultHomeLayout,
  insertionInColumn,
  moveByKey,
  moveCard,
  shownLayout,
} from './home-layout.ts'

describe('shownLayout', () => {
  it('a config without a layout shows the cards as before, pipeline cards at the end of the right column in their Settings order', () => {
    expect(shownLayout(defaultHomeLayout, ['open-prs', 'nightly'])).toEqual({
      left: ['needs-attention', 'continue'],
      right: ['vault', 'pipelines', 'open-prs', 'nightly'],
    })
  })

  it('drops ids that no longer exist and appends new pipeline cards', () => {
    const layout = {
      left: ['open-prs', 'gone', 'needs-attention'],
      right: ['vault', 'from-a-newer-version', 'continue'],
    }
    expect(shownLayout(layout, ['open-prs', 'fresh'])).toEqual({
      left: ['open-prs', 'needs-attention'],
      right: ['vault', 'continue', 'pipelines', 'fresh'],
    })
  })

  it('a stored layout with the code graph card of an older version shows without it', () => {
    const stored = {
      left: ['needs-attention', 'continue'],
      right: ['vault', 'pipelines', 'code-graph'],
    }
    expect(shownLayout(stored, [])).toEqual(defaultHomeLayout)
  })
})

describe('moveCard', () => {
  it('moves a card within its column and to the other one', () => {
    expect(moveCard(defaultHomeLayout, 'pipelines', 'right', 0)).toEqual({
      left: ['needs-attention', 'continue'],
      right: ['pipelines', 'vault'],
    })
    expect(moveCard(defaultHomeLayout, 'vault', 'left', 0)).toEqual({
      left: ['vault', 'needs-attention', 'continue'],
      right: ['pipelines'],
    })
    expect(moveCard(defaultHomeLayout, 'needs-attention', 'right', 99)).toEqual({
      left: ['continue'],
      right: ['vault', 'pipelines', 'needs-attention'],
    })
  })
})

describe('moveByKey', () => {
  it('moves by arrow keys on a wide grid and stops at the ends', () => {
    expect(moveByKey(defaultHomeLayout, 'pipelines', 'ArrowUp', false)).toEqual({
      left: ['needs-attention', 'continue'],
      right: ['pipelines', 'vault'],
    })
    expect(moveByKey(defaultHomeLayout, 'needs-attention', 'ArrowDown', false)).toEqual({
      left: ['continue', 'needs-attention'],
      right: ['vault', 'pipelines'],
    })
    expect(moveByKey(defaultHomeLayout, 'vault', 'ArrowUp', false)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'continue', 'ArrowDown', false)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'continue', 'ArrowRight', false)).toEqual({
      left: ['needs-attention'],
      right: ['vault', 'continue', 'pipelines'],
    })
    expect(moveByKey(defaultHomeLayout, 'pipelines', 'ArrowLeft', false)).toEqual({
      left: ['needs-attention', 'pipelines', 'continue'],
      right: ['vault'],
    })
    expect(moveByKey(defaultHomeLayout, 'vault', 'ArrowRight', false)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'continue', 'ArrowLeft', false)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'unknown', 'ArrowUp', false)).toBeNull()
  })

  it('moves across the boundary on one column and ignores left and right there', () => {
    expect(moveByKey(defaultHomeLayout, 'continue', 'ArrowDown', true)).toEqual({
      left: ['needs-attention'],
      right: ['continue', 'vault', 'pipelines'],
    })
    expect(moveByKey(defaultHomeLayout, 'vault', 'ArrowUp', true)).toEqual({
      left: ['needs-attention', 'continue', 'vault'],
      right: ['pipelines'],
    })
    expect(moveByKey(defaultHomeLayout, 'needs-attention', 'ArrowUp', true)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'pipelines', 'ArrowDown', true)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'continue', 'ArrowRight', true)).toBeNull()
    expect(moveByKey(defaultHomeLayout, 'vault', 'ArrowLeft', true)).toBeNull()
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
