import { useEffect, useState } from 'react'
import { refreshTurn } from '../domain/refresh-turn.ts'
import { RefreshIcon } from './icons.tsx'

// A button that reads something again. Its icon turns from the click until what `onRefresh`
// returned is over and `busy` is false, and at least LEAST_MS, because most reads are too quick
// to be seen. A click while it turns does nothing.
export function RefreshButton({
  label,
  onRefresh,
  busy = false,
  disabled = false,
}: {
  label: string
  onRefresh: () => void | Promise<unknown>
  busy?: boolean
  disabled?: boolean
}) {
  const [turning, setTurning] = useState(false)
  const [turn] = useState(() => refreshTurn(setTurning))
  useEffect(() => turn.setBusy(busy), [turn, busy])
  useEffect(() => () => turn.stop(), [turn])
  return (
    <button
      className="icon-button refresh-button"
      aria-label={label}
      title={label}
      aria-busy={turning}
      disabled={disabled}
      onClick={() => turn.click(onRefresh)}
    >
      <RefreshIcon />
    </button>
  )
}
