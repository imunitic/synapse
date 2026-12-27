// What the brain holds and what glows in it, shared with the rail, the panel and the tabs: the
// context, and the hook that reads it.

import { createContext, useContext } from 'react'
import type { BrainMessage } from '../../shared/brain.ts'
import type { BrainList } from '../domain/brain.ts'
import type { Glows } from '../domain/brain-glow.ts'
import type { LoadState } from './useLoad.ts'

// What the brain's provider gives.
export interface BrainApi {
  // Read only while something shows it, so before that it is loading or as it was last read.
  list: LoadState<BrainList>
  reload: () => void
  glows: Glows
  // Hands on each message of the one subscription, also `began`, until the answer is called.
  listen: (onMessage: (message: BrainMessage) => void) => () => void
}

// What BrainProvider (its own file, so that a hot update cannot make a second context) supplies.
export const BrainContext = createContext<BrainApi | null>(null)

// The brain of the surrounding provider.
export function useBrain(): BrainApi {
  const api = useContext(BrainContext)
  if (api === null) throw new Error('useBrain needs a BrainProvider')
  return api
}
