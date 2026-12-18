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
  readReportCard,
  readViewCard,
  viewPathField,
} from '../domain/home-cards.ts'
import type { Page } from '../state/state.ts'
import { useWatch } from '../state/useWatch.ts'
import { transport } from '../transport/index.ts'
import { RefreshIcon } from './icons.tsx'
import { ResultBody } from './PipelineResultCard.tsx'

type Read = Awaited<ReturnType<typeof readViewCard>> | { status: 'loading' }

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
  const [version, setVersion] = useState(0)
  const reread = useCallback(() => setVersion((v) => v + 1), [])
  useWatch('vault', reread)
  useEffect(() => {
    let current = true
    const reading = isReportCard(card)
      ? readReportCard(transport, card)
      : readViewCard(transport, card)
    void reading.then((next) => {
      if (current) setRead(next)
    })
    return () => {
      current = false
    }
  }, [card, version])
  const kind = isReportCard(card) ? 'report' : 'view'
  const shown = read.status === 'ready' ? layOut(card.view, read.result, viewPathField) : null
  const settings: Page = { kind: 'settings', section: 'home' }
  return (
    <section className="card home-result" aria-label={card.title}>
      <div className="card-head">
        {handle}
        <h2 className="card-title">{card.title}</h2>
        <button className="icon-button" aria-label="Refresh" title="Refresh" onClick={reread}>
          <RefreshIcon />
        </button>
      </div>
      {read.status === 'loading' && <p className="muted small">Reading the {kind}.</p>}
      {read.status === 'missing' && (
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
      {read.status === 'failed' && (
        <p className="small home-result-failed" role="alert">
          The {kind} could not be read: {read.error}
        </p>
      )}
      {shown !== null && (
        <ResultBody laidOut={shown.laidOut} onOpenNote={(path) => onOpen({ kind: 'note', path })} />
      )}
      {shown !== null && shown.misfits.length > 0 && (
        <p className="muted small">The rows do not fit the layout in {shown.misfits.join(', ')}.</p>
      )}
    </section>
  )
}
