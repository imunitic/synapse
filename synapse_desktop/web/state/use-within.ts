// Whether the person is in a part of the page.

import { useCallback, useEffect, useRef, type RefObject } from 'react'

// Whether a key press is the person's in the element: it goes to something in it, or the last press
// of the pointer was in it. A press on a part that takes no focus, and in some browsers on a button,
// leaves the focus elsewhere.
export function useWithin(element: RefObject<HTMLElement | null>): (key: Event) => boolean {
  const pressed = useRef(false)
  useEffect(() => {
    const press = (event: Event) => {
      pressed.current = element.current?.contains(event.target as Node) ?? false
    }
    window.addEventListener('pointerdown', press, true)
    return () => window.removeEventListener('pointerdown', press, true)
  }, [element])
  return useCallback(
    (key: Event) =>
      pressed.current || (element.current?.contains(key.target as Node | null) ?? false),
    [element],
  )
}
