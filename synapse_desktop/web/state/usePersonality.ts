// The personality, read again when it may have changed.

import { useEffect, useRef } from 'react'
import { readPersonality, type PersonalityRead } from '../domain/personality.ts'
import { transport } from '../transport/index.ts'
import { useBrain } from './brain.ts'
import { usePageVisible } from './page-visible.tsx'
import { useLoad, type LoadState } from './useLoad.ts'

// What was read, and when.
export interface PersonalityNow {
  read: PersonalityRead
  at: number
}

async function load(): Promise<PersonalityNow> {
  const read = await readPersonality(transport)
  return { read, at: Date.now() }
}

// Reads the personality when the tab comes to the front and whenever the list of the brain was read
// again: there is no event of its own for a trait that showed.
export function usePersonality(): LoadState<PersonalityNow> {
  const { list } = useBrain()
  const visible = usePageVisible()
  const { state, reload } = useLoad(load)
  const followed = useRef(list)

  useEffect(() => {
    if (!visible || list.status === 'loading' || list === followed.current) return
    followed.current = list
    reload()
  }, [visible, list, reload])

  return state
}
