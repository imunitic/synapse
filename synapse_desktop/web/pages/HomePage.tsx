// The Home page.

import { useCapabilities } from '../state/capabilities.ts'
import {
  useCallback,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type ReactNode,
} from 'react'
import {
  attentionFailures,
  attentionGroups,
  showsAttention,
  type AttentionInputs,
  type Source,
} from '../domain/attention.ts'
import { listExecutions, type ExecutionSummary } from '../domain/executions.ts'
import { sessionRows } from '../domain/home.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from '../state/config.tsx'
import { ItemRow } from '../components/AttentionRows.tsx'
import { FoldTitle } from '../components/FoldTitle.tsx'
import { RefreshButton } from '../components/RefreshButton.tsx'
import { SetupCheckCard } from '../components/SetupCheckCard.tsx'
import { PipelineResultCard } from '../components/PipelineResultCard.tsx'
import { VaultResultCard } from '../components/VaultResultCard.tsx'
import { homeCardTitle } from '../domain/card-folds.ts'
import { isPipelineCard } from '../domain/home-cards.ts'
import { useCardOpen } from '../state/useCardOpen.ts'
import { useHomeCards } from '../state/useHomeCards.ts'
import type { Page, TerminalKind, TerminalSession } from '../state/state.ts'
import { StatusBadge } from '../components/StatusBadge.tsx'
import { useLoad, type LoadState } from '../state/useLoad.ts'
import {
  defaultHomeLayout,
  moveByKey,
  moveCard,
  shownLayout,
  type ArrowKey,
  type HomeList,
} from '../domain/home-layout.ts'
import { useListDrag } from '../layout/use-list-drag.ts'
import type { HomeLayout } from '../../shared/transport.ts'

const REFRESH_MS = 30_000

function asSource<T>(state: LoadState<T>): Source<T> {
  return state
}

// The things worth looking at: a run that waits, a harness that is broken and
// runs that went wrong. A source that failed is said so, and the rest still show.
// With nothing to say there is no notice.
function NeedsAttention({
  inputs,
  onRefresh,
  reading,
  onOpen,
}: {
  inputs: AttentionInputs
  onRefresh: () => void
  reading: boolean
  onOpen: (page: Page) => void
}) {
  if (!showsAttention(inputs)) return null
  const groups = attentionGroups(inputs)
  const failures = attentionFailures(inputs)
  return (
    <section className="card" aria-label="Needs attention">
      <div className="card-head">
        <h2 className="card-title">Needs attention</h2>
        <RefreshButton label="Refresh" onRefresh={onRefresh} busy={reading} />
      </div>
      {groups.map((group) => (
        <div key={group.key} className="attention-group" data-group={group.key}>
          <h3 className="attention-title">
            {group.title}
            <span className="count-pill">{group.items.length}</span>
          </h3>
          <ul className="attention-list">
            {group.items.map((item) => (
              <ItemRow key={item.key} item={item} onOpen={onOpen} />
            ))}
          </ul>
        </div>
      ))}
      {failures.map((failure) => (
        <p key={failure.source} role="alert" className="small">
          Could not read {failure.source}: {failure.error}
        </p>
      ))}
    </section>
  )
}

// What is going now: pipeline runs, and the terminals that are open.
function RunningNow({
  runs,
  terminals,
  onOpen,
  onSelectTerminal,
}: {
  runs: LoadState<ExecutionSummary[]>
  terminals: readonly TerminalSession[]
  onOpen: (page: Page) => void
  onSelectTerminal: (id: string) => void
}) {
  const [open, toggle] = useCardOpen('home-running-now', true)
  const running = runs.status === 'ready' ? runs.data.filter((r) => r.status === 'running') : []
  const rows = sessionRows(terminals, running)
  if (running.length === 0 && rows.length === 0) return null
  return (
    <section className="card" aria-label="Running now">
      <FoldTitle open={open} onToggle={toggle}>
        {homeCardTitle('Running now', open, running.length + rows.length)}
      </FoldTitle>
      {open && (
        <ul className="attention-list">
          {running.map((run) => (
            <li key={run.id}>
              <button
                className="attention-item attention-link run-row"
                onClick={() => onOpen({ kind: 'execution', id: run.id })}
              >
                <span className="attention-label">
                  {run.pipeline ?? 'A pipeline'}
                  {run.currentStep !== null && (
                    <span className="muted small"> · step {run.currentStep}</span>
                  )}
                </span>
                <StatusBadge status="running" />
              </button>
            </li>
          ))}
          {rows.map((row) => (
            <li key={row.id}>
              <button
                className="attention-item attention-link"
                onClick={() => (row.kind === 'run' ? onOpen(row.page) : onSelectTerminal(row.id))}
              >
                <span className="attention-label">
                  {row.label}
                  <span className="muted small"> · {row.kind === 'run' ? 'run' : 'terminal'}</span>
                </span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

// The narrow layout, where the two columns stand as one list; the same width as in `shell.css`.
const ONE_COLUMN = '(max-width: 1100px)'

// The small handle in an arranged card's header: the arrow keys move the card. The page puts focus
// back on the moved card's handle, so the next key moves it again. Dragging is done on the header.
function HomeCardHandle({ title, onKey }: { title: string; onKey: (key: ArrowKey) => void }) {
  function keyDown(event: KeyboardEvent<HTMLButtonElement>) {
    const key = event.key
    if (key !== 'ArrowUp' && key !== 'ArrowDown' && key !== 'ArrowLeft' && key !== 'ArrowRight') {
      return
    }
    event.preventDefault()
    onKey(key)
  }
  return (
    <button
      type="button"
      className="icon-button home-card-handle"
      aria-label={`Move ${title}`}
      title={`Move ${title}`}
      onKeyDown={keyDown}
    >
      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true" fill="currentColor">
        <circle cx="4" cy="2.5" r="1.1" />
        <circle cx="8" cy="2.5" r="1.1" />
        <circle cx="4" cy="6" r="1.1" />
        <circle cx="8" cy="6" r="1.1" />
        <circle cx="4" cy="9.5" r="1.1" />
        <circle cx="8" cy="9.5" r="1.1" />
      </svg>
    </button>
  )
}

function QuickActions({
  onOpen,
  onStartTerminal,
}: {
  onOpen: (page: Page) => void
  onStartTerminal: (kind: TerminalKind) => void
}) {
  const capabilities = useCapabilities()
  return (
    <div className="quick-actions" role="group" aria-label="Quick actions">
      {capabilities.shell && (
        <button className="secondary" onClick={() => onStartTerminal('Shell')}>
          New shell
        </button>
      )}
      <button
        className="secondary"
        onClick={() => onOpen({ kind: 'create', definition: 'pipeline' })}
      >
        New pipeline
      </button>
    </div>
  )
}

// Where things stand: what needs attention, what is going, and a card for each
// part of Synapse.
export function HomePage({
  onOpen,
  terminals,
  onSelectTerminal,
  onStartTerminal,
}: {
  onOpen: (page: Page) => void
  terminals: readonly TerminalSession[]
  onSelectTerminal: (id: string) => void
  onStartTerminal: (kind: TerminalKind) => void
}) {
  const { state: config, save } = useConfig()
  const loadRuns = useCallback(() => listExecutions(transport), [])
  const loadHarnesses = useCallback(async () => (await transport.getIntegrations()).harnesses, [])
  const runs = useLoad(loadRuns, REFRESH_MS)
  const harnesses = useLoad(loadHarnesses, REFRESH_MS)

  const homeCards = useHomeCards()
  const refreshHours = config.status === 'ready' ? config.config.homeRefreshHours : 2
  const homeColumns = config.status === 'ready' ? config.config.homeColumns : 'left-wider'
  // Decided on the config: the cards of `useHomeCards` are empty while they are read.
  const noCards = config.status === 'ready' && config.config.homeCards.length === 0
  // A move is shown at once and saved as a whole layout. Until the save answers, the moved layout is
  // kept here, so the next move starts from it; a save that fails leaves the layout as the config
  // has it, unless a later move is still waiting for its own answer.
  const [pending, setPending] = useState<HomeLayout | null>(null)
  const layout = shownLayout(
    pending ?? (config.status === 'ready' ? config.config.homeLayout : defaultHomeLayout),
    homeCards.cards.map((view) => view.card.id),
  )
  // Saves go one after another: two config writes at once can trip over each other in the host.
  const saving = useRef<Promise<void>>(Promise.resolve())
  function saveLayout(homeLayout: HomeLayout) {
    setPending(homeLayout)
    const settled = () => setPending((current) => (current === homeLayout ? null : current))
    saving.current = saving.current.then(() => save({ homeLayout }).then(settled, settled))
  }
  const root = useRef<HTMLDivElement>(null)
  // The card moved with the keys, whose handle gets focus back once the move is drawn: a move to
  // another list draws a new handle, and the old one is gone.
  const focusAfterMove = useRef<string | null>(null)
  useLayoutEffect(() => {
    const id = focusAfterMove.current
    if (id === null) return
    focusAfterMove.current = null
    root.current
      ?.querySelector<HTMLButtonElement>(
        `.home-slot[data-card="${CSS.escape(id)}"] .home-card-handle`,
      )
      ?.focus()
  })
  const drag = useListDrag({
    root,
    listSelector: '.home-list',
    itemSelector: '.home-slot',
    lists: layout,
    onMove: (id, list, index) => saveLayout(moveCard(layout, id, list, index)),
  })

  const now = new Date()
  const inputs: AttentionInputs = {
    config:
      config.status === 'ready'
        ? { status: 'ready', data: config.config }
        : config.status === 'loading'
          ? { status: 'loading' }
          : { status: 'failed', error: config.error },
    runs: asSource(runs.state),
    integrations: asSource(harnesses.state),
    now,
  }

  function refresh() {
    runs.reload()
    harnesses.reload()
  }

  function handleOf(id: string, title: string): ReactNode {
    const onKey = (key: ArrowKey) => {
      const moved = moveByKey(layout, id, key, window.matchMedia(ONE_COLUMN).matches)
      if (moved === null) return
      focusAfterMove.current = id
      saveLayout(moved)
    }
    return <HomeCardHandle title={title} onKey={onKey} />
  }

  // The card drawn for an id of the layout, or null for one the layout keeps but nothing draws.
  function cardOf(id: string): ReactNode {
    const view = homeCards.cards.find((candidate) => candidate.card.id === id)
    if (view === undefined) return null
    if (!isPipelineCard(view.card)) {
      return (
        <VaultResultCard card={view.card} onOpen={onOpen} handle={handleOf(id, view.card.title)} />
      )
    }
    return (
      <PipelineResultCard
        view={view}
        refreshHours={refreshHours}
        now={now}
        onRefresh={() => homeCards.refresh(view.card).catch(() => undefined)}
        onOpen={onOpen}
        handle={handleOf(id, view.card.title)}
      />
    )
  }

  // One of the three lists, with its cards.
  function listOf(list: HomeList, className: string): ReactNode {
    return (
      <div className={`home-list ${className}`} data-over={drag.over === list ? '' : undefined}>
        {layout[list].map((id, index) => {
          const card = cardOf(id)
          if (card === null) return null
          const dragged = drag.dragging === id
          return (
            <div
              key={id}
              className="home-slot"
              data-card={id}
              data-dragging={dragged ? '' : undefined}
              data-drop={drag.markOf(list, index)}
              style={
                dragged
                  ? { transform: `translate(${drag.offset.x}px, ${drag.offset.y}px)` }
                  : undefined
              }
              onPointerDown={(event) => {
                if ((event.target as Element).closest('.card-head') !== null) {
                  drag.press(event, id)
                }
              }}
            >
              {card}
            </div>
          )
        })}
      </div>
    )
  }

  return (
    <div className="page full home">
      <header className="home-head">
        <h1 className="page-title">Home</h1>
        <QuickActions onOpen={onOpen} onStartTerminal={onStartTerminal} />
      </header>
      <SetupCheckCard onOpen={onOpen} onStartTerminal={onStartTerminal} />
      <NeedsAttention
        inputs={inputs}
        onRefresh={refresh}
        reading={runs.reading || harnesses.reading}
        onOpen={onOpen}
      />
      <RunningNow
        runs={runs.state}
        terminals={terminals}
        onOpen={onOpen}
        onSelectTerminal={onSelectTerminal}
      />
      {noCards ? (
        <p className="muted home-empty">
          Home has no cards. Add them in the{' '}
          <button
            type="button"
            className="link"
            onClick={() => onOpen({ kind: 'settings', section: 'home' })}
          >
            settings of Home
          </button>
          .
        </p>
      ) : (
        <div
          className="home-sections"
          ref={root}
          data-dragging={drag.dragging === null ? undefined : ''}
        >
          {listOf('wide', 'home-wide')}
          <div className="home-grid" data-columns={homeColumns}>
            {listOf('left', 'home-column')}
            {listOf('right', 'home-column')}
          </div>
        </div>
      )}
    </div>
  )
}
