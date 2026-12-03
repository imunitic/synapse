import { useRef, useState, type PointerEvent, type RefObject } from 'react'
import { insertionInColumn, type HomeColumn } from '../domain/home-layout.ts'

// How far the pointer moves before a press on a card becomes a drag, so that a click stays a click.
const DRAG_THRESHOLD_PX = 4

// A press on one of these is a click and never starts a drag; the card's handle is the exception.
const CLICKABLE = 'a, input, select, button:not(.home-card-handle)'

const COLUMNS: readonly HomeColumn[] = ['left', 'right']

interface Drop {
  column: HomeColumn
  index: number
}

// Dragging items between the columns of a grid. It follows the pointer and not the browser's drag
// and drop, which the desktop window keeps for files dropped on it. A press past a few pixels is a
// drag, which ends with no move on Escape, on `pointercancel`, or when let go outside every column.
// The columns are the children of `grid` that match `columnSelector`, left then right; the items
// of a column match `itemSelector` and stand in the order of `columns`. A drop index counts the
// column without the dragged item.
export function useColumnDrag({
  grid,
  columnSelector,
  itemSelector,
  columns,
  onMove,
}: {
  grid: RefObject<HTMLElement | null>
  columnSelector: string
  itemSelector: string
  columns: { left: readonly string[]; right: readonly string[] }
  onMove: (id: string, column: HomeColumn, index: number) => void
}) {
  const [dragging, setDragging] = useState<string | null>(null)
  const [offset, setOffset] = useState({ x: 0, y: 0 })
  const [drop, setDrop] = useState<Drop | null>(null)
  // The latest columns, for a drag that began before they changed.
  const current = useRef(columns)
  current.current = columns

  function changes(id: string, target: Drop): boolean {
    const { left, right } = current.current
    const from: HomeColumn = left.includes(id) ? 'left' : 'right'
    const fromIndex = (from === 'left' ? left : right).indexOf(id)
    return target.column !== from || target.index !== fromIndex
  }

  function press(event: PointerEvent<HTMLElement>, id: string) {
    if (event.button !== 0 || (event.target as Element).closest(CLICKABLE) !== null) return
    const startX = event.clientX
    const startY = event.clientY
    let active = false
    let point: Drop | null = null

    function locate(x: number, y: number): Drop | null {
      const element = grid.current
      if (element === null) return null
      const columnElements = [...element.children].filter((child): child is HTMLElement =>
        child.matches(columnSelector),
      )
      for (const [position, columnElement] of columnElements.entries()) {
        const column = COLUMNS[position]
        if (column === undefined) break
        const box = columnElement.getBoundingClientRect()
        if (x < box.left || x > box.right || y < box.top || y > box.bottom) continue
        const ids = current.current[column]
        const spans = [...columnElement.querySelectorAll<HTMLElement>(itemSelector)]
          .filter((_, index) => ids[index] !== id)
          .map((item) => {
            const rect = item.getBoundingClientRect()
            return { top: rect.top, height: rect.height }
          })
        return { column, index: insertionInColumn(spans, y) }
      }
      return null
    }
    function move(moved: globalThis.PointerEvent) {
      const dx = moved.clientX - startX
      const dy = moved.clientY - startY
      if (!active) {
        if (Math.max(Math.abs(dx), Math.abs(dy)) < DRAG_THRESHOLD_PX) return
        active = true
        setDragging(id)
      }
      setOffset({ x: dx, y: dy })
      point = locate(moved.clientX, moved.clientY)
      setDrop(point)
    }
    function stop(commit: boolean) {
      window.removeEventListener('pointermove', move)
      window.removeEventListener('pointerup', up)
      window.removeEventListener('pointercancel', cancel)
      window.removeEventListener('keydown', key)
      if (commit && active && point !== null && changes(id, point)) {
        onMove(id, point.column, point.index)
      }
      setDragging(null)
      setOffset({ x: 0, y: 0 })
      setDrop(null)
    }
    function up(released: globalThis.PointerEvent) {
      if (active) point = locate(released.clientX, released.clientY)
      stop(true)
    }
    function cancel() {
      stop(false)
    }
    function key(pressed: KeyboardEvent) {
      if (pressed.key === 'Escape') stop(false)
    }
    window.addEventListener('pointermove', move)
    window.addEventListener('pointerup', up)
    window.addEventListener('pointercancel', cancel)
    window.addEventListener('keydown', key)
  }

  // Where the marker shows: only a drop that would move the card.
  const marked = dragging !== null && drop !== null && changes(dragging, drop) ? drop : null

  // The marker the card at `index` of `column` (counting every card drawn) shows: a line before
  // the card at the drop index, or after the last card for a drop at the end of the column.
  function markOf(column: HomeColumn, index: number): 'before' | 'after' | undefined {
    if (marked === null || marked.column !== column) return undefined
    const ids = columns[column]
    const others = ids.filter((other) => other !== dragging)
    const id = ids[index]
    if (id === undefined || id === dragging) return undefined
    if (others.indexOf(id) === marked.index) return 'before'
    if (marked.index === others.length && id === others[others.length - 1]) return 'after'
    return undefined
  }

  return { dragging, offset, press, markOf }
}
