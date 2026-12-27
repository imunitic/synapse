// Following changes to the files the host watches.

import { useEffect, useRef, useState } from 'react'
import type { WatchPlace } from '../../shared/transport.ts'
import { hiddenReads } from '../domain/hidden-reads.ts'
import { transport } from '../transport/index.ts'
import { usePageVisible } from './page-visible.tsx'

// Calls `onChange` when something under the place changed, for as long as the component shows.
// While the page is hidden a change is only recorded; `onChange` runs once when the page shows.
export function useWatch(place: WatchPlace, onChange: () => void): void {
  const visible = usePageVisible()
  const latest = useRef(onChange)
  const showing = useRef(visible)
  const [reads] = useState(() => hiddenReads(() => latest.current()))
  useEffect(() => {
    latest.current = onChange
  })
  useEffect(() => {
    showing.current = visible
    reads.setVisible(visible)
  }, [reads, visible])
  useEffect(
    () =>
      transport.watch(place, () => {
        if (showing.current) latest.current()
        else reads.change()
      }),
    [place, reads],
  )
}
