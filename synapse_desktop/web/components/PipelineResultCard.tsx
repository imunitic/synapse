// A Home card that shows the final result of a pipeline's last completed run, in the view the card
// names. What it shows is decided in `domain/home-cards.ts`; this only lays it out. It never shows
// raw JSON.

import {
  isPipelineCard,
  isStale,
  layOut,
  misfitsText,
  rowCount,
  type LaidOut,
  type ListRow,
} from '../domain/home-cards.ts'
import { homeCardKey, homeCardTitle } from '../domain/card-folds.ts'
import { timeAgo } from '../domain/format.ts'
import { useCardOpen } from '../state/useCardOpen.ts'
import type { HomeCardView } from '../state/useHomeCards.ts'
import type { Page } from '../state/state.ts'
import { FoldTitle } from './FoldTitle.tsx'
import { MarkdownText } from './MarkdownText.tsx'
import { RefreshButton } from './RefreshButton.tsx'
import { WebLink } from './WebLink.tsx'
import { useState, type ReactNode } from 'react'
import { transport } from '../transport/index.ts'
import { WorkingLine } from './WorkingLine.tsx'

// A Home card of a pipeline: the last result, and whether a run is going or failed. Folded, its header
// says what would be missed.
export function PipelineResultCard({
  view,
  refreshHours,
  now,
  onRefresh,
  onOpen,
  handle,
}: {
  view: HomeCardView
  refreshHours: number
  now: Date
  onRefresh: () => Promise<unknown>
  onOpen: (page: Page) => void
  // The handle to move the card on Home, shown first in its header.
  handle?: ReactNode
}) {
  const { card, runs, result, work, missing, startError } = view
  const pipeline = isPipelineCard(card) ? card.pipeline : ''
  const [stopping, setStopping] = useState<string | null>(null)
  const [open, toggle] = useCardOpen(homeCardKey(card.id), true)
  const failed = runs.failedSince
  const running = runs.running !== null
  const ended = runs.lastCompleted?.ended ?? null
  const shown = result === null ? null : layOut(card.view, result)
  const rows = shown === null ? null : rowCount(shown.laidOut)
  const stale = !missing && ended !== null && isStale(ended, refreshHours, now)
  const wrong = missing || failed !== null || startError !== null
  const settings: Page = { kind: 'settings', section: 'home' }
  // The run is recorded in the card's own records folder, which its page reads.
  const openRun = (id: string) =>
    void transport
      .homeCardFolder(card.id)
      .then(({ records }) => onOpen({ kind: 'execution', id, records }))
  return (
    <section className="card home-result" aria-label={card.title}>
      <div className="card-head">
        {handle}
        <FoldTitle open={open} onToggle={toggle}>
          {homeCardTitle(card.title, open, rows)}
        </FoldTitle>
        {!open && stale && <span className="home-result-stale">Stale</span>}
        {!open && wrong && (
          <span className="small home-result-failed">{missing ? 'Not defined' : 'Failed'}</span>
        )}
        {!missing && (
          <div className="row">
            {running && <span className="small muted">Running</span>}
            <RefreshButton
              label={running ? 'Running' : 'Refresh'}
              onRefresh={onRefresh}
              busy={running}
              disabled={running}
            />
          </div>
        )}
      </div>
      {open && missing && (
        <>
          <p className="muted small">
            The pipeline <code>{pipeline}</code> is no longer defined.
          </p>
          <div className="home-result-actions">
            <button className="secondary" onClick={() => onOpen(settings)}>
              Edit the card
            </button>
            <button className="secondary" onClick={() => onOpen(settings)}>
              Remove the card
            </button>
          </div>
        </>
      )}
      {open && !missing && ended !== null && (
        <p className="muted small home-result-age">
          {timeAgo(ended, now)}
          {stale && <span className="home-result-stale">Stale</span>}
        </p>
      )}
      {open && !missing && runs.running !== null && work !== null && (
        <WorkingLine
          harness={work.harness}
          startedAt={startedAt(runs.running.started)}
          doing="refreshing"
          action={work.line}
          stopping={stopping === runs.running.id}
          onStop={() => {
            const id = runs.running?.id
            if (id === undefined) return
            setStopping(id)
            transport.stopRun(id).catch(() => setStopping(null))
          }}
        />
      )}
      {open && !missing && runs.lastCompleted === null && !running && (
        <p className="muted small">It has not run yet. Refresh it to run the pipeline.</p>
      )}
      {open && !missing && runs.lastCompleted === null && running && (
        <p className="muted small">The first run is going.</p>
      )}
      {open && shown !== null && <ResultBody laidOut={shown.laidOut} />}
      {open && shown !== null && shown.misfits.length > 0 && (
        <p className="muted small">{misfitsText(shown.misfits)}</p>
      )}
      {open && failed !== null && (
        <p className="small home-result-failed" role="alert">
          The last refresh failed.{' '}
          <button className="link" onClick={() => openRun(failed.id)}>
            Open the run
          </button>
        </p>
      )}
      {open && !missing && startError !== null && (
        <p className="small home-result-failed" role="alert">
          The run could not start: {startError}
        </p>
      )}
    </section>
  )
}

// When a run began, in milliseconds; now when the record does not say.
function startedAt(started: string | null): number {
  const time = started === null ? Number.NaN : Date.parse(started)
  return Number.isNaN(time) ? Date.now() : time
}

// A laid-out result. A row with a note opens it on a click, when `onOpenNote` is given.
export function ResultBody({
  laidOut,
  onOpenNote,
}: {
  laidOut: LaidOut
  onOpenNote?: (path: string) => void
}) {
  switch (laidOut.layout) {
    case 'text':
      return <MarkdownText text={laidOut.markdown} />
    case 'tiles':
      return (
        <div className="tiles">
          {laidOut.tiles.map((tile) => (
            <div key={tile.label} className="tile count" data-tone={tile.tone}>
              <span className="tile-value">{tile.value}</span>
              <span className="tile-label">{tile.label}</span>
            </div>
          ))}
        </div>
      )
    case 'list':
      if (laidOut.groups.length === 0) return <p className="muted small">Nothing to show.</p>
      return (
        <div className="home-result-groups">
          {laidOut.groups.map((group, index) => (
            <div key={group.heading ?? `none-${index}`} className="attention-group">
              {group.heading !== null && <h3 className="attention-title">{group.heading}</h3>}
              <ul className="attention-list">
                {group.rows.map((row, rowIndex) =>
                  // A row that only opens a note or a web page is one link over the whole row.
                  // A row with a second link or details keeps its parts.
                  row.link2 === undefined &&
                  row.details === undefined &&
                  ((row.note !== undefined && onOpenNote !== undefined) ||
                    row.link !== undefined) ? (
                    <li key={rowIndex}>
                      {row.note !== undefined && onOpenNote !== undefined ? (
                        <button
                          className="attention-item attention-link home-result-row"
                          onClick={() => onOpenNote(row.note ?? '')}
                        >
                          <RowText row={row} />
                        </button>
                      ) : (
                        <WebLink
                          className="attention-item attention-link home-result-row"
                          href={row.link ?? ''}
                        >
                          <RowText row={row} />
                        </WebLink>
                      )}
                    </li>
                  ) : (
                    <li
                      key={rowIndex}
                      className="attention-item attention-link home-result-row row-with-parts"
                    >
                      <span className="attention-label">
                        {row.note !== undefined && onOpenNote !== undefined ? (
                          <button className="link" onClick={() => onOpenNote(row.note ?? '')}>
                            {row.title}
                          </button>
                        ) : row.link !== undefined ? (
                          <WebLink href={row.link}>{row.title}</WebLink>
                        ) : (
                          row.title
                        )}
                        {row.badge !== undefined && (
                          <span className="chip-plain home-result-badge" data-tone={row.tone}>
                            {row.badge}
                          </span>
                        )}
                      </span>
                      {/* The subtitle and the second link share one line, so a row takes two. */}
                      {(row.subtitle !== undefined || row.link2 !== undefined) && (
                        <span className="small home-result-meta">
                          {row.subtitle !== undefined && (
                            <span className="muted attention-detail">{row.subtitle}</span>
                          )}
                          {row.subtitle !== undefined && row.link2 !== undefined && (
                            <span className="muted" aria-hidden="true">
                              ·
                            </span>
                          )}
                          {row.link2 !== undefined && (
                            <WebLink href={row.link2}>{row.link2Label}</WebLink>
                          )}
                        </span>
                      )}
                      {/* Folded until opened, so a long text does not push the other rows down. */}
                      {row.details !== undefined && (
                        <details className="small home-result-details">
                          <summary className="muted">{row.detailsLabel}</summary>
                          <p className="home-result-details-text">{row.details}</p>
                        </details>
                      )}
                    </li>
                  ),
                )}
              </ul>
            </div>
          ))}
        </div>
      )
  }
}

// The title of a row with its badge, and the subtitle under it.
function RowText({ row }: { row: ListRow }) {
  return (
    <>
      <span className="attention-label">
        {row.title}
        {row.badge !== undefined && (
          <span className="chip-plain home-result-badge" data-tone={row.tone}>
            {row.badge}
          </span>
        )}
      </span>
      {row.subtitle !== undefined && (
        <span className="muted small attention-detail">{row.subtitle}</span>
      )}
    </>
  )
}
