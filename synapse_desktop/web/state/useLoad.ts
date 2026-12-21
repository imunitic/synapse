import { useCallback, useEffect, useRef, useState } from 'react'
import { hiddenReads } from '../domain/hidden-reads.ts'
import { usePageVisible } from './page-visible.tsx'
import { useConnected } from './reconnected.ts'

export type LoadState<T> =
  { status: 'loading' } | { status: 'ready'; data: T } | { status: 'failed'; error: string }

// Runs `load` when the component appears and again on `reload`, or every
// `refreshMs` when given, when `reloadKey` changes, and when the connection
// comes back. `load` must be the same function on every render.
// A reload keeps the data on screen until the new data arrives.
// While the page is hidden it does not reload; it reloads once when the page shows.
export function useLoad<T>(
  load: () => Promise<T>,
  refreshMs?: number,
  reloadKey?: number,
): { state: LoadState<T>; reload: () => void } {
  const [state, setState] = useState<LoadState<T>>({ status: 'loading' })
  const [version, setVersion] = useState(0)
  const visible = usePageVisible()
  const showing = useRef(visible)
  const [reads] = useState(() => hiddenReads(() => setVersion((v) => v + 1)))

  useEffect(() => {
    showing.current = visible
    reads.setVisible(visible)
    // What was read before the page was hidden may have changed elsewhere, so it reads once on show.
    if (!visible) reads.change()
  }, [reads, visible])

  useEffect(() => {
    let current = true
    load()
      .then((data) => current && setState({ status: 'ready', data }))
      .catch((error: unknown) => current && setState({ status: 'failed', error: String(error) }))
    return () => {
      current = false
    }
  }, [load, version, reloadKey])

  useEffect(() => {
    if (refreshMs === undefined) return
    const timer = setInterval(() => {
      if (showing.current) setVersion((v) => v + 1)
      else reads.change()
    }, refreshMs)
    return () => clearInterval(timer)
  }, [refreshMs, reads])

  const reload = useCallback(() => setVersion((v) => v + 1), [])
  // What was read before the connection dropped may be stale, and a read that failed while it
  // was down would stay failed.
  useConnected((reconnect) => {
    if (!reconnect && state.status !== 'failed') return
    if (showing.current) reload()
    else reads.change()
  })
  return { state, reload }
}
