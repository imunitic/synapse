// The summaries of child runs.

import { useEffect, useMemo, useState } from 'react'
import { readAgain } from '../domain/child-runs.ts'
import { readSummary, type ExecutionSummary } from '../domain/executions.ts'
import { transport } from '../transport/index.ts'

const POLL_MS = 2500

// The summaries of the child runs `ids` names, by id: each one's status, the step it is on and
// how many steps it has run. Read again while any of them runs, or while one that cannot be read
// yet is in `pending` (by default every id); a summary that cannot be read is left out. `records`
// is the Home card's records folder, where a card run's children record too.
export function useChildRuns(
  ids: readonly string[],
  records?: string,
  pending: readonly string[] = ids,
): ReadonlyMap<string, ExecutionSummary> {
  const key = ids.join(',')
  const wanted = useMemo(() => (key === '' ? [] : key.split(',')), [key])
  const pendingKey = pending.join(',')
  const waiting = useMemo(
    () => new Set(pendingKey === '' ? [] : pendingKey.split(',')),
    [pendingKey],
  )
  const [summaries, setSummaries] = useState<ReadonlyMap<string, ExecutionSummary>>(new Map())

  useEffect(() => {
    if (wanted.length === 0) {
      setSummaries((now) => (now.size === 0 ? now : new Map()))
      return
    }
    let current = true
    let timer: ReturnType<typeof setTimeout> | undefined
    const read = async () => {
      const found = new Map<string, ExecutionSummary>()
      await Promise.all(
        wanted.map(async (id) => {
          const summary = await readSummary(transport, id, records).catch(() => null)
          if (summary !== null) found.set(id, summary)
        }),
      )
      if (!current) return
      setSummaries(found)
      if (readAgain(wanted, found, waiting)) timer = setTimeout(() => void read(), POLL_MS)
    }
    void read()
    return () => {
      current = false
      if (timer !== undefined) clearTimeout(timer)
    }
  }, [wanted, records, waiting])

  return summaries
}
