// Whether a card is open, kept for each card in local storage, so that it stays after a restart.

import { useState } from 'react'
import { readCardOpen, writeCardOpen } from '../domain/card-folds.ts'

// Whether the card is open, and what folds or unfolds it.
export function useCardOpen(storageKey: string, openByDefault: boolean): [boolean, () => void] {
  const [open, setOpen] = useState(() => readCardOpen(localStorage, storageKey, openByDefault))
  return [
    open,
    () => {
      setOpen(!open)
      writeCardOpen(localStorage, storageKey, !open, openByDefault)
    },
  ]
}
