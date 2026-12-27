// Where the arranged Home cards show, and how a drag or an arrow key moves one.
// Pure: no DOM and no React, so the page and the drag hook stay thin.

import { defaultHomeLayout } from '../../shared/calls.ts'
import type { HomeLayout } from '../../shared/transport.ts'

export { defaultHomeLayout }

// A list that Home cards are arranged in.
export type HomeList = 'wide' | 'left' | 'right'
// A part of the page: the wide cards, or the two columns.
export type HomeSection = 'wide' | 'columns'
// A key that moves a card.
export type ArrowKey = 'ArrowUp' | 'ArrowDown' | 'ArrowLeft' | 'ArrowRight'

// The layout as the page draws it. Ids that are not in `cardIds` are dropped. Cards no list names
// are appended to the end of the right column, in the order of `cardIds`.
export function shownLayout(layout: HomeLayout, cardIds: readonly string[]): HomeLayout {
  const known = new Set(cardIds)
  const wide = layout.wide.filter((id) => known.has(id))
  const left = layout.left.filter((id) => known.has(id))
  const right = layout.right.filter((id) => known.has(id))
  const placed = new Set([...wide, ...left, ...right])
  const missing = cardIds.filter((id) => !placed.has(id))
  return { wide, left, right: [...right, ...missing] }
}

// The layout with `id` taken out and put at `index` of `list`. `index` counts the list without
// the moved card, and is clamped to its length.
export function moveCard(
  layout: HomeLayout,
  id: string,
  list: HomeList,
  index: number,
): HomeLayout {
  const without: HomeLayout = {
    wide: layout.wide.filter((other) => other !== id),
    left: layout.left.filter((other) => other !== id),
    right: layout.right.filter((other) => other !== id),
  }
  const target = [...without[list]]
  target.splice(Math.max(0, Math.min(index, target.length)), 0, id)
  return { ...without, [list]: target }
}

// The layout after an arrow key on the card `id`, or null when the key does nothing.
// ↑ and ↓ move within the list. From the top of a column ↑ goes to the end of the wide section,
// and from the end of the wide section ↓ goes to the top of the left column. ← and → move to the
// other column at the same index, and do nothing on a wide card. On one column the right column
// stands below the left one, so ↑ and ↓ cross between them, and ← and → do nothing.
export function moveByKey(
  layout: HomeLayout,
  id: string,
  key: ArrowKey,
  oneColumn: boolean,
): HomeLayout | null {
  const lists: readonly HomeList[] = ['wide', 'left', 'right']
  const list = lists.find((name) => layout[name].includes(id))
  if (list === undefined) return null
  const index = layout[list].indexOf(id)
  const last = layout[list].length - 1

  if (key === 'ArrowLeft' || key === 'ArrowRight') {
    if (oneColumn || list === 'wide') return null
    const other: HomeList = key === 'ArrowLeft' ? 'left' : 'right'
    if (other === list) return null
    return moveCard(layout, id, other, index)
  }

  if (key === 'ArrowUp') {
    if (index > 0) return moveCard(layout, id, list, index - 1)
    if (list === 'wide') return null
    if (oneColumn && list === 'right') return moveCard(layout, id, 'left', layout.left.length)
    return moveCard(layout, id, 'wide', layout.wide.length)
  }

  if (index < last) return moveCard(layout, id, list, index + 1)
  if (list === 'wide') return moveCard(layout, id, 'left', 0)
  if (oneColumn && list === 'left') return moveCard(layout, id, 'right', 0)
  return null
}

// The section the card `id` shows in. A card no list names shows in the right column.
export function sectionOf(layout: HomeLayout, id: string): HomeSection {
  return layout.wide.includes(id) ? 'wide' : 'columns'
}

// The layout with the card `id` in `section`: the same object when it is there already, else the
// card at the end of the wide section or of the right column.
export function placeInSection(layout: HomeLayout, id: string, section: HomeSection): HomeLayout {
  if (sectionOf(layout, id) === section) return layout
  const list: HomeList = section === 'wide' ? 'wide' : 'right'
  return moveCard(layout, id, list, layout[list].length)
}

// The drop index in a list for a pointer at `y`: before the first card whose vertical middle is
// below `y`, else the end of the list.
export function insertionInList(
  spans: readonly { top: number; height: number }[],
  y: number,
): number {
  const index = spans.findIndex((span) => span.top + span.height / 2 > y)
  return index === -1 ? spans.length : index
}
