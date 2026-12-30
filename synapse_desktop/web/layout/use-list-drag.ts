// The hook behind dragging items between lists with the pointer.

import { useLayoutEffect, useRef, useState, type PointerEvent, type RefObject } from 'react'
import { insertionInList, type HomeList } from '../domain/home-layout.ts'

// How far the pointer moves before a press on a card becomes a drag, so that a click stays a click.
const DRAG_THRESHOLD_PX = 4

// A press on one of these is a click and never starts a drag; the card's handle and its title, which
// folds it, are the exceptions.
const CLICKABLE = 'a, input, select, button:not(.home-card-handle, .card-fold)'

// Lets the click pass that the browser may send after a drag, so that a card dragged by its title
// does not fold too.
function ignoreClickOfDrag() {
  const ignore = (click: MouseEvent) => {
    click.preventDefault()
    click.stopPropagation()
  }
  window.addEventListener('click', ignore, { capture: true, once: true })
  // It comes right after the button is let go, or not at all.
  setTimeout(() => window.removeEventListener('click', ignore, { capture: true }), 0)
}

// The lists in the order they stand in the document.
const LISTS: readonly HomeList[] = ['wide', 'left', 'right']

interface Drop {
  list: HomeList
  index: number
}

// Dragging items between lists. It follows the pointer and not the browser's drag and drop, which
// the app uses only for files dropped on it. A press past a few pixels is a drag, which ends with
// no move on Escape, on `pointercancel`, or when let go outside every list.
// The lists are the elements inside `root` that match `listSelector`, in the document order wide,
// left, right; the items of a list match `itemSelector` and stand in the order of `lists`. A drop
// index counts the list without the dragged item. `over` is the list under the pointer.
export function useListDrag({
  root,
  listSelector,
  itemSelector,
  lists,
  onMove,
}: {
  root: RefObject<HTMLElement | null>
  listSelector: string
  itemSelector: string
  lists: Record<HomeList, readonly string[]>
  onMove: (id: string, list: HomeList, index: number) => void
}) {
  const [dragging, setDragging] = useState<string | null>(null)
  const [pointerOffset, setPointerOffset] = useState({ x: 0, y: 0 })
  const [drop, setDrop] = useState<Drop | null>(null)
  // The latest lists, for a drag that began before they changed.
  const current = useRef(lists)
  current.current = lists

  // The pressed item and where its top was at the press. The drop areas shown during a drag can
  // push the item's place down; `shift` is how far, and is taken from the offset so that the item
  // stays under the pointer.
  const pressed = useRef<{ item: HTMLElement; top: number } | null>(null)
  const [shift, setShift] = useState(0)
  const offset = { x: pointerOffset.x, y: pointerOffset.y - shift }
  useLayoutEffect(() => {
    if (dragging === null || pressed.current === null) return
    const place = pressed.current.item.getBoundingClientRect().top - offset.y
    const moved = place - pressed.current.top
    // Less than half a pixel is rounding, and must not draw again.
    if (Math.abs(moved - shift) >= 0.5) setShift(moved)
  }, [dragging, offset.y, shift])

  function changes(id: string, target: Drop): boolean {
    const from = LISTS.find((list) => current.current[list].includes(id))
    return target.list !== from || target.index !== current.current[from].indexOf(id)
  }

  function press(event: PointerEvent<HTMLElement>, id: string) {
    if (event.button !== 0 || (event.target as Element).closest(CLICKABLE) !== null) return
    const startX = event.clientX
    const startY = event.clientY
    const item = event.currentTarget
    pressed.current = { item, top: item.getBoundingClientRect().top }
    let active = false
    let point: Drop | null = null

    function locate(x: number, y: number): Drop | null {
      const listElements = root.current?.querySelectorAll<HTMLElement>(listSelector) ?? []
      for (const [position, listElement] of [...listElements].entries()) {
        const list = LISTS[position]
        if (list === undefined) break
        const box = listElement.getBoundingClientRect()
        if (x < box.left || x > box.right || y < box.top || y > box.bottom) continue
        const ids = current.current[list]
        const spans = [...listElement.querySelectorAll<HTMLElement>(itemSelector)]
          .filter((_, index) => ids[index] !== id)
          .map((item) => {
            const rect = item.getBoundingClientRect()
            return { top: rect.top, height: rect.height }
          })
        return { list, index: insertionInList(spans, y) }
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
      setPointerOffset({ x: dx, y: dy })
      point = locate(moved.clientX, moved.clientY)
      setDrop(point)
    }
    function stop(commit: boolean) {
      window.removeEventListener('pointermove', move)
      window.removeEventListener('pointerup', up)
      window.removeEventListener('pointercancel', cancel)
      window.removeEventListener('keydown', key)
      if (commit && active && point !== null && changes(id, point)) {
        onMove(id, point.list, point.index)
      }
      setDragging(null)
      setPointerOffset({ x: 0, y: 0 })
      setShift(0)
      pressed.current = null
      setDrop(null)
    }
    function up(released: globalThis.PointerEvent) {
      if (active) ignoreClickOfDrag()
      if (active) point = locate(released.clientX, released.clientY)
      stop(true)
    }
    function cancel() {
      stop(false)
    }
    function key(typed: KeyboardEvent) {
      if (typed.key !== 'Escape') return
      // The button is still down, and its click comes once it is let go.
      if (active) window.addEventListener('pointerup', ignoreClickOfDrag, { once: true })
      stop(false)
    }
    window.addEventListener('pointermove', move)
    window.addEventListener('pointerup', up)
    window.addEventListener('pointercancel', cancel)
    window.addEventListener('keydown', key)
  }

  // Where the marker shows: only a drop that would move the card.
  const marked = dragging !== null && drop !== null && changes(dragging, drop) ? drop : null

  // The marker the card at `index` of `list` (counting every card drawn) shows: a line before
  // the card at the drop index, or after the last card for a drop at the end of the list.
  function markOf(list: HomeList, index: number): 'before' | 'after' | undefined {
    if (marked === null || marked.list !== list) return undefined
    const ids = lists[list]
    const others = ids.filter((other) => other !== dragging)
    const id = ids[index]
    if (id === undefined || id === dragging) return undefined
    if (others.indexOf(id) === marked.index) return 'before'
    if (marked.index === others.length && id === others[others.length - 1]) return 'after'
    return undefined
  }

  return { dragging, over: drop?.list ?? null, offset, press, markOf }
}
