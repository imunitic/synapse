import { useCallback, useState } from 'react'
import { UsagePanel } from '../components/UsagePanel.tsx'
import {
  ageText,
  describe,
  dot,
  figureText,
  headlineLimit,
  saysNoUsage,
  shownInBar,
} from '../domain/usage.ts'
import { useConfig } from '../state/config.tsx'
import { useUsage } from '../state/useUsage.ts'

// The bar at the foot of the window: the work directory, settings trouble and the harnesses' usage.
export function StatusBar() {
  const { state, reloadError } = useConfig()
  const workDir =
    state.status === 'ready'
      ? (state.config.workDir ?? 'none')
      : state.status === 'failed'
        ? 'unavailable'
        : '…'
  const { event, now } = useUsage()
  const [open, setOpen] = useState(false)
  const close = useCallback(() => setOpen(false), [])
  const readings = event?.readings ?? []
  const shown = readings.filter(shownInBar)

  return (
    <footer className="statusbar">
      <span className="mono">work dir: {workDir}</span>
      {state.status === 'ready' && reloadError !== null && (
        <span className="statusbar-error" role="alert" title={reloadError}>
          The settings file could not be read; the last good settings stay.
        </span>
      )}
      {/* No `mono` class here: the docs screenshots select `.statusbar .mono`. */}
      <div className="statusbar-usage">
        {shown.map((reading) => (
          <button
            key={reading.harness}
            type="button"
            className="usage-item"
            aria-label={describe(reading, now)}
            aria-expanded={open}
            title={
              reading.observedAt === null ? undefined : `Read ${ageText(reading.observedAt, now)}`
            }
            onClick={() => setOpen((was) => !was)}
          >
            <span className={`usage-dot usage-dot-${dot(reading, now)}`} aria-hidden="true" />
            {reading.harness} {limitPrefix(headlineLimit(reading, now))}
            {figureText(reading, now)}
          </button>
        ))}
        {saysNoUsage(event?.readings ?? null) && (
          <button
            type="button"
            className="usage-item"
            aria-expanded={open}
            onClick={() => setOpen((was) => !was)}
          >
            <span className="usage-dot usage-dot-grey" aria-hidden="true" />
            No usage
          </button>
        )}
        {open && readings.length > 0 && (
          <UsagePanel readings={readings} now={now} onClose={close} />
        )}
      </div>
    </footer>
  )
}

// `5h ` or `week ` before the figure, so the bar says which limit it shows without opening the panel.
function limitPrefix(limit: string | null): string {
  return limit === null ? '' : `${limit} `
}
