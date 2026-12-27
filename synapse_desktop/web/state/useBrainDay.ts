// The events of one day of the brain.

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  boundsOf,
  dayOfTime,
  forgottenIn,
  HOUR_MS,
  mergeLive,
  readDay,
  type Happening,
} from '../domain/brain-day.ts'
import { transport } from '../transport/index.ts'
import { useBrain } from './brain.ts'
import { usePageVisible } from './page-visible.tsx'
import { useLoad, type LoadState } from './useLoad.ts'

// What happened on a day, read when the page shows and again when the host begins to follow the
// brain. What comes in meanwhile is in it too. `live` is only that, also when the day cannot be read.
// `forgotten` has the ids that were forgotten on the day or after it.
export function useBrainDay(day: string): {
  state: LoadState<Happening[]>
  live: readonly Happening[]
  forgotten: ReadonlySet<string>
  reload: () => void
} {
  const { listen } = useBrain()
  const [live, setLive] = useState<readonly Happening[]>([])
  const read = useCallback(async () => ({ day, ...(await readDay(transport, day)) }), [day])
  const { state: answer, reload } = useLoad(read)

  // A hidden page does not read: it reads when it shows.
  const visible = usePageVisible()
  const showing = useRef(visible)
  useEffect(() => {
    showing.current = visible
  }, [visible])

  useEffect(
    () =>
      listen((message) => {
        if ('began' in message) {
          if (showing.current) reload()
          return
        }
        const at = Date.now()
        const from = boundsOf(dayOfTime(at)).start - HOUR_MS
        setLive((before) => [...before.filter((held) => held.at >= from), { event: message, at }])
      }),
    [listen, reload],
  )

  const state = useMemo<LoadState<Happening[]>>(() => {
    if (answer.status !== 'ready') return answer
    // The answer for the day before is there until the new one comes.
    if (answer.data.day !== day) return { status: 'loading' }
    const { start, end } = boundsOf(day)
    const ofDay = live.filter(({ at }) => at >= start - HOUR_MS && at < end)
    return { status: 'ready', data: mergeLive(answer.data.happenings, ofDay) }
  }, [answer, live, day])

  const forgotten = useMemo(() => {
    const read = answer.status === 'ready' && answer.data.day === day ? answer.data.forgotten : []
    return new Set([...read, ...forgottenIn(live)])
  }, [answer, live, day])

  return { state, live, forgotten, reload }
}
