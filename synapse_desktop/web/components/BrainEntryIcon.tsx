// The icon that says what an entry of the brain is.

import type { ReactNode } from 'react'
import type { BrainIconName } from '../domain/brain.ts'
import { BulbIcon, CheckCircleIcon, FlagIcon, HistoryIcon, PinIcon } from './icons.tsx'

const ICONS: Record<BrainIconName, ReactNode> = {
  stand: <FlagIcon />,
  experience: <HistoryIcon />,
  intention: <CheckCircleIcon size={15} />,
  pinned: <PinIcon />,
  fragment: <BulbIcon />,
}

// With a label it has that name for a screen reader. Without one it is decoration.
export function BrainEntryIcon({
  icon,
  label,
}: {
  icon: BrainIconName
  label?: string
}): ReactNode {
  const naming =
    label === undefined ? { 'aria-hidden': true } : { role: 'img', 'aria-label': label }
  return (
    <span className="brain-mark" data-icon={icon} {...naming}>
      {ICONS[icon]}
    </span>
  )
}
