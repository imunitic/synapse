// Where the arranged Home cards show, and how a drag or an arrow key moves one.
// Pure: no DOM and no React, so the page and the drag hook stay thin.

import { builtInHomeCardIds, defaultHomeLayout } from '../../shared/calls.ts'
import type { HomeLayout } from '../../shared/transport.ts'

export { builtInHomeCardIds, defaultHomeLayout }

export type HomeColumn = 'left' | 'right'
export type ArrowKey = 'ArrowUp' | 'ArrowDown' | 'ArrowLeft' | 'ArrowRight'

// The layout as the page draws it. Ids that are neither built in nor a pipeline card in `cardIds`
// are dropped. Built-in cards and pipeline cards the layout does not name are appended to the end
// of the right column, the pipeline cards in the order of `cardIds`.
export function shownLayout(layout: HomeLayout, cardIds: readonly string[]): HomeLayout {
  const known = new Set<string>([...builtInHomeCardIds, ...cardIds])
  const left = layout.left.filter((id) => known.has(id))
  const right = layout.right.filter((id) => known.has(id))
  const placed = new Set([...left, ...right])
  const missing = [...builtInHomeCardIds, ...cardIds].filter((id) => !placed.has(id))
  return { left, right: [...right, ...missing] }
}

// The layout with `id` taken out and put at `index` of `column`. `index` counts the column
// without the moved card, and is clamped to its length.
export function moveCard(
  layout: HomeLayout,
  id: string,
  column: HomeColumn,
  index: number,
): HomeLayout {
  const without: HomeLayout = {
    left: layout.left.filter((other) => other !== id),
    right: layout.right.filter((other) => other !== id),
  }
  const target = [...without[column]]
  target.splice(Math.max(0, Math.min(index, target.length)), 0, id)
  return { ...without, [column]: target }
}

// The layout after an arrow key on the card `id`, or null when the key does nothing.
// On a wide grid ↑ and ↓ move within the column and stop at its ends, ← and → move to the other
// column at the same index. On one column the cards are the left column then the right one, so
// ↑ and ↓ cross between them, and ← and → do nothing.
export function moveByKey(
  layout: HomeLayout,
  id: string,
  key: ArrowKey,
  oneColumn: boolean,
): HomeLayout | null {
  const column: HomeColumn | null = layout.left.includes(id)
    ? 'left'
    : layout.right.includes(id)
      ? 'right'
      : null
  if (column === null) return null
  const index = layout[column].indexOf(id)
  const last = layout[column].length - 1

  if (key === 'ArrowLeft' || key === 'ArrowRight') {
    if (oneColumn) return null
    const other: HomeColumn = key === 'ArrowLeft' ? 'left' : 'right'
    if (other === column) return null
    return moveCard(layout, id, other, index)
  }

  if (key === 'ArrowUp') {
    if (index > 0) return moveCard(layout, id, column, index - 1)
    if (oneColumn && column === 'right') return moveCard(layout, id, 'left', layout.left.length)
    return null
  }

  if (index < last) return moveCard(layout, id, column, index + 1)
  if (oneColumn && column === 'left') return moveCard(layout, id, 'right', 0)
  return null
}

// The drop index in a column for a pointer at `y`: before the first card whose vertical middle is
// below `y`, else the end of the column.
export function insertionInColumn(
  spans: readonly { top: number; height: number }[],
  y: number,
): number {
  const index = spans.findIndex((span) => span.top + span.height / 2 > y)
  return index === -1 ? spans.length : index
}
