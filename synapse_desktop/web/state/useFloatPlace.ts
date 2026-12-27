// The place of a list that floats next to a box.

import { useLayoutEffect, useState, type RefObject } from 'react'
import { floatPlace, type FloatPlace } from '../domain/float-place.ts'

// Where a list of this size, in rem, floats next to the box while it shows; null while it does not.
// The box is looked at on every frame, since it moves without an event when what is around it grows.
export function useFloatPlace(
  box: RefObject<HTMLElement | null>,
  showing: boolean,
  widthRem: number,
  maxHeightRem: number,
): FloatPlace | null {
  const [place, setPlace] = useState<FloatPlace | null>(null)
  useLayoutEffect(() => {
    if (!showing) {
      setPlace(null)
      return
    }
    let frame = 0
    const look = () => {
      if (box.current !== null) {
        const rem = parseFloat(getComputedStyle(document.documentElement).fontSize)
        const next = floatPlace(
          box.current.getBoundingClientRect(),
          { width: widthRem * rem, maxHeight: maxHeightRem * rem },
          { width: window.innerWidth, height: window.innerHeight },
        )
        setPlace((now) => (JSON.stringify(now) === JSON.stringify(next) ? now : next))
      }
      frame = requestAnimationFrame(look)
    }
    look()
    return () => cancelAnimationFrame(frame)
  }, [box, showing, widthRem, maxHeightRem])
  return place
}
