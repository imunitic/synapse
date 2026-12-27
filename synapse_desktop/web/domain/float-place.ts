// Where a list that floats over the page goes, next to the box it belongs to.

// The edges of the box a floating list belongs to, in the window's pixels.
export interface Box {
  left: number
  top: number
  bottom: number
}

// Where a floating list goes, in the window's pixels.
export interface FloatPlace {
  left: number
  // One of the two is set: the list hangs from its top, or stands on its bottom.
  top?: number
  bottom?: number
  maxHeight: number
}

const GAP = 4
// How far the list stays from the edges of the window.
const MARGIN = 8

// Over the box when the list fits there or there is no more room under it, else under the box: what
// comes after the box, such as the buttons of a dialog, stays free. It is no higher than the room
// there is, and moved left when it would leave the window.
export function floatPlace(
  box: Box,
  list: { width: number; maxHeight: number },
  view: { width: number; height: number },
): FloatPlace {
  const over = box.top - GAP - MARGIN
  const under = view.height - box.bottom - GAP - MARGIN
  const left = Math.max(MARGIN, Math.min(box.left, view.width - list.width - MARGIN))
  if (over >= list.maxHeight || over >= under) {
    return {
      left,
      bottom: view.height - box.top + GAP,
      maxHeight: Math.max(0, Math.min(list.maxHeight, over)),
    }
  }
  return { left, top: box.bottom + GAP, maxHeight: Math.max(0, Math.min(list.maxHeight, under)) }
}
