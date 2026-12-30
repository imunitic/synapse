import type { ReactNode } from 'react'
import { ChevronIcon } from './icons.tsx'

// The title of a card, which folds and unfolds the card with a click.
export function FoldTitle({
  open,
  onToggle,
  children,
}: {
  open: boolean
  onToggle: () => void
  children: ReactNode
}) {
  return (
    <h2 className="card-title">
      <button type="button" className="card-fold" aria-expanded={open} onClick={onToggle}>
        <ChevronIcon open={open} />
        {children}
      </button>
    </h2>
  )
}
