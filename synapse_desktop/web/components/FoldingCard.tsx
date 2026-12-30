import type { ReactNode } from 'react'
import { useCardOpen } from '../state/useCardOpen.ts'
import { FoldTitle } from './FoldTitle.tsx'

// A card of the execution page that folds with a click on its title. A person's choice is kept
// per card, for every page, in local storage. Folded, it shows only its title and count.
export function FoldingCard({
  label,
  count,
  storageKey,
  openByDefault,
  children,
}: {
  label: string
  count: string
  storageKey: string
  openByDefault: boolean
  children: ReactNode
}) {
  const [open, toggle] = useCardOpen(storageKey, openByDefault)
  return (
    <section className="card" aria-label={label}>
      <FoldTitle open={open} onToggle={toggle}>
        {`${label} · ${count}`}
      </FoldTitle>
      {open && children}
    </section>
  )
}
