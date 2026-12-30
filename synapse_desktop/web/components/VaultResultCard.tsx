// A Home card that shows the rows of a view or a report of the vault, in the layout the card names;
// a report's rows are grouped under the titles of its sections. It reads the view or report each
// time it shows and when the vault changes; it has no run, so it is never stale. A click on a row
// opens its note. What it shows is decided in `domain/home-cards.ts`.

import { useCallback, useEffect, useState, type ReactNode } from 'react'
import type { ReportHomeCard, ViewHomeCard } from '../../shared/transport.ts'
import {
  cardSource,
  isReportCard,
  layOut,
  misfitsText,
  readReportCard,
  readViewCard,
  rowCount,
  viewPathField,
} from '../domain/home-cards.ts'
import { homeCardKey, homeCardTitle } from '../domain/card-folds.ts'
import { vaultErrorText } from '../domain/views.ts'
import type { Page } from '../state/state.ts'
import { useCardOpen } from '../state/useCardOpen.ts'
import { useWatch } from '../state/useWatch.ts'
import { transport } from '../transport/index.ts'
import { FoldTitle } from './FoldTitle.tsx'
import { ResultBody } from './PipelineResultCard.tsx'
import { RefreshButton } from './RefreshButton.tsx'

type Read = Awaited<ReturnType<typeof readViewCard>> | { status: 'loading' }

// A Home card of a view or a report of the vault, read again when the vault changes, also while it is
// folded.
export function VaultResultCard({
  card,
  onOpen,
  handle,
}: {
  card: ViewHomeCard | ReportHomeCard
  onOpen: (page: Page) => void
  // The handle to move the card on Home, shown first in its header.
  handle?: ReactNode
}) {
  const [read, setRead] = useState<Read>({ status: 'loading' })
  const [open, toggle] = useCardOpen(homeCardKey(card.id), true)
  const [version, setVersion] = useState(0)
  // The version last answered.
  const [answered, setAnswered] = useState(0)
  const reread = useCallback(() => setVersion((v) => v + 1), [])
  useWatch('vault', reread)
  useEffect(() => {
    let current = true
    const reading = isReportCard(card)
      ? readReportCard(transport, card)
      : readViewCard(transport, card)
    void reading.then((next) => {
      if (!current) return
      setRead(next)
      setAnswered(version)
    })
    return () => {
      current = false
    }
  }, [card, version])
  const kind = isReportCard(card) ? 'report' : 'view'
  const shown = read.status === 'ready' ? layOut(card.view, read.result, viewPathField) : null
  // The app has its own words for a missing vault: a state to set up, not an error.
  const noVault = read.status === 'failed' && vaultErrorText(read.error) !== read.error
  const rows = shown === null ? null : rowCount(shown.laidOut)
  const settings: Page = { kind: 'settings', section: 'home' }
  return (
    <section className="card home-result" aria-label={card.title}>
      <div className="card-head">
        {handle}
        <FoldTitle open={open} onToggle={toggle}>
          {homeCardTitle(card.title, open, rows)}
        </FoldTitle>
        {!open && (read.status === 'missing' || (read.status === 'failed' && !noVault)) && (
          <span className="small home-result-failed">
            {read.status === 'missing' ? 'Not defined' : 'Failed'}
          </span>
        )}
        <RefreshButton label="Refresh" onRefresh={reread} busy={answered !== version} />
      </div>
      {open && read.status === 'loading' && <p className="muted small">Reading the {kind}.</p>}
      {open && read.status === 'missing' && (
        <>
          <p className="muted small">
            The {kind} <code>{cardSource(card)}</code> is no longer defined.
          </p>
          <div className="home-result-actions">
            <button className="secondary" onClick={() => onOpen(settings)}>
              Edit the card
            </button>
          </div>
        </>
      )}
      {open && noVault && <p className="muted small">{vaultErrorText(read.error)}</p>}
      {open && read.status === 'failed' && !noVault && (
        <p className="small home-result-failed" role="alert">
          The {kind} could not be read: {read.error}
        </p>
      )}
      {open && shown !== null && (
        <ResultBody laidOut={shown.laidOut} onOpenNote={(path) => onOpen({ kind: 'note', path })} />
      )}
      {open && shown !== null && shown.misfits.length > 0 && (
        <p className="muted small">{misfitsText(shown.misfits)}</p>
      )}
    </section>
  )
}
