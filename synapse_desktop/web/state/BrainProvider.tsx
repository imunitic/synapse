// Follows the brain with one subscription for the whole page and shares its list and what glows
// through BrainContext. It follows only while the window shows and something needs it.

import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import type { BrainMessage } from '../../shared/brain.ts'
import { readBrain, type BrainList } from '../domain/brain.ts'
import { changesList, glowsAfter, withoutOld, type Glows } from '../domain/brain-glow.ts'
import { transport } from '../transport/index.ts'
import { BrainContext, type BrainApi } from './brain.ts'
import { useConfig } from './config.tsx'
import type { LoadState } from './useLoad.ts'

// How long after the last of a burst of events the list is read again.
const SETTLE_MS = 500

function isVisible(): boolean {
  return document.visibilityState === 'visible'
}

function useWindowVisible(): boolean {
  const [visible, setVisible] = useState(isVisible)
  useEffect(() => {
    const look = () => setVisible(isVisible())
    look()
    document.addEventListener('visibilitychange', look)
    return () => document.removeEventListener('visibilitychange', look)
  }, [])
  return visible
}

// Follows the brain and gives the components under it its entries and glows.
export function BrainProvider({
  listShown,
  children,
}: {
  // Whether the panel of the brain or the tab of an entry, of the map or of the personality
  // shows.
  listShown: boolean
  children: ReactNode
}) {
  const { state: config } = useConfig()
  const iconGlows = config.status === 'ready' && config.config.brainGlow
  const windowVisible = useWindowVisible()
  const following = windowVisible && (iconGlows || listShown)
  const reading = windowVisible && listShown

  const [list, setList] = useState<LoadState<BrainList>>({ status: 'loading' })
  const [glows, setGlows] = useState<Glows>(() => new Map())
  // Counts the reads, so that an answer which a later one has overtaken is dropped.
  const turn = useRef(0)

  const reload = useCallback(() => {
    const mine = ++turn.current
    const take = (next: LoadState<BrainList>) => {
      if (mine === turn.current) setList(next)
    }
    readBrain(transport)
      .then((data) => take({ status: 'ready', data }))
      .catch((error: unknown) => take({ status: 'failed', error: String(error) }))
  }, [])

  const listeners = useRef(new Set<(message: BrainMessage) => void>())
  const listen = useCallback((onMessage: (message: BrainMessage) => void) => {
    const { current } = listeners
    current.add(onMessage)
    return () => {
      current.delete(onMessage)
    }
  }, [])

  // Read by the subscription, which goes on when the list comes and goes.
  const readingNow = useRef(reading)
  const settle = useRef<ReturnType<typeof setTimeout>>(undefined)

  useEffect(() => {
    readingNow.current = reading
    if (reading) reload()
    return () => clearTimeout(settle.current)
  }, [reading, reload])

  useEffect(() => {
    if (!following) return
    return transport.watchBrain((message) => {
      for (const listener of listeners.current) listener(message)
      if ('began' in message) {
        if (readingNow.current) reload()
        return
      }
      setGlows((now) => glowsAfter(now, message, Date.now()))
      if (!readingNow.current || !changesList(message)) return
      clearTimeout(settle.current)
      settle.current = setTimeout(reload, SETTLE_MS)
    })
  }, [following, reload])

  // One timer, for the glow that ends next.
  useEffect(() => {
    if (glows.size === 0) return
    const next = Math.min(...[...glows.values()].map((glow) => glow.until))
    // At least `next`, so that a timer that is early still takes the glow out.
    const timer = setTimeout(
      () => setGlows((now) => withoutOld(now, Math.max(next, Date.now()))),
      Math.max(0, next - Date.now()),
    )
    return () => clearTimeout(timer)
  }, [glows])

  const api = useMemo<BrainApi>(
    () => ({ list, reload, glows, listen }),
    [list, reload, glows, listen],
  )
  return <BrainContext value={api}>{children}</BrainContext>
}
