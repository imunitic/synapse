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
  isSettled,
  loadVaultAttention,
  type AttentionInputs,
  type GraphLine,
  type Source,
  type VaultAttention,
} from '../domain/attention.ts'
import { listDefinitions } from '../domain/definitions.ts'
import { timeAgo } from '../domain/format.ts'
import { healthLine } from '../domain/graph-health.ts'
import { listGraphs } from '../domain/graph-search.ts'
import { recentlyUpdated, titleOf } from '../domain/notes.ts'
import { recentlyOpened } from '../domain/recent.ts'
import { listExecutions, type ExecutionSummary } from '../domain/executions.ts'
import { recentRuns, runCounts, sessionRows, vaultCounts } from '../domain/home.ts'
import { describeVault } from '../domain/vaults.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from '../state/config.tsx'
import { ItemRow } from '../components/AttentionRows.tsx'
import { remember } from './graph/namespace.ts'
import { RefreshIcon } from '../components/icons.tsx'
import { SetupCheckCard } from '../components/SetupCheckCard.tsx'
import { PipelineResultCard } from '../components/PipelineResultCard.tsx'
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
} from '../domain/home-layout.ts'
import { useColumnDrag } from '../layout/use-column-drag.ts'
import type { HomeLayout } from '../../shared/transport.ts'

const REFRESH_MS = 30_000

function asSource<T>(state: LoadState<T>): Source<T> {
  return state
}

// The things worth looking at: a harness that is broken, runs that went wrong
// and what the vault wants decided. A source that failed is said so, and the
// rest still show.
function NeedsAttention({
  inputs,
  onRefresh,
  onOpen,
  handle,
}: {
  inputs: AttentionInputs
  onRefresh: () => void
  onOpen: (page: Page) => void
  handle?: ReactNode
}) {
  const groups = attentionGroups(inputs)
  const failures = attentionFailures(inputs)
  const settled = isSettled(inputs)
  return (
    <section className="card" aria-label="Needs attention">
      <div className="card-head">
        {handle}
        <h2 className="card-title">Needs attention</h2>
        <button className="icon-button" aria-label="Refresh" onClick={onRefresh}>
          <RefreshIcon />
        </button>
      </div>
      {!settled && groups.length === 0 && <p className="muted">Looking…</p>}
      {settled && groups.length === 0 && failures.length === 0 && (
        <p className="muted">Nothing needs attention.</p>
      )}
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

// Where to pick up: the notes opened in the app lately, and the notes the vault
// says were updated last.
function Continue({ onOpen, handle }: { onOpen: (page: Page) => void; handle?: ReactNode }) {
  const loadUpdated = useCallback(() => recentlyUpdated(transport, 6), [])
  const updated = useLoad(loadUpdated, REFRESH_MS)
  const opened = recentlyOpened(5)
  const now = new Date()
  if (opened.length === 0 && updated.state.status !== 'ready') return null
  if (opened.length === 0 && updated.state.status === 'ready' && updated.state.data.length === 0) {
    return null
  }
  const open = (path: string) => onOpen({ kind: 'note', path })
  return (
    <section className="card" aria-label="Continue">
      <div className="card-head">
        {handle}
        <h2 className="card-title">Continue where you left off</h2>
      </div>
      {opened.length > 0 && (
        <div className="attention-group">
          <h3 className="attention-title">Opened lately</h3>
          <ul className="attention-list">
            {opened.map((path) => (
              <li key={path}>
                <button className="attention-item attention-link" onClick={() => open(path)}>
                  <span className="attention-label">{titleOf(path)}</span>
                  <span className="muted small attention-detail">{path}</span>
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
      {updated.state.status === 'ready' && updated.state.data.length > 0 && (
        <div className="attention-group">
          <h3 className="attention-title">Updated lately</h3>
          <ul className="attention-list">
            {updated.state.data.map((note) => (
              <li key={note.path}>
                <button
                  className="attention-item attention-link run-row"
                  onClick={() => open(note.path)}
                >
                  <span className="attention-label">{note.title}</span>
                  <span className="muted small">{timeAgo(note.updated, now)}</span>
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  )
}

// The vault at a glance: where it is, how many notes, and the counts of what
// waits for a decision.
function VaultSummary({
  vault,
  onOpen,
  handle,
}: {
  vault: LoadState<VaultAttention>
  onOpen: (page: Page) => void
  handle?: ReactNode
}) {
  const path = vault.status === 'ready' && vault.data.configured ? vault.data.vault : null
  const load = useCallback(
    () => (path === null ? Promise.resolve(null) : transport.inspectVault(path)),
    [path],
  )
  const { state: info } = useLoad(load)
  return (
    <section className="card" aria-label="Vault">
      <div className="card-head">
        {handle}
        <h2 className="card-title">Vault</h2>
        {vault.status === 'ready' && vault.data.configured && (
          <button className="link" onClick={() => onOpen({ kind: 'vault' })}>
            Open the status
          </button>
        )}
      </div>
      {vault.status === 'loading' && <p className="muted">Looking…</p>}
      {vault.status === 'failed' && <p className="muted">It could not be read.</p>}
      {vault.status === 'ready' && !vault.data.configured && (
        <p className="muted">
          No vault is chosen.{' '}
          <button className="link" onClick={() => onOpen({ kind: 'settings', section: 'vault' })}>
            Choose one
          </button>
        </p>
      )}
      {vault.status === 'ready' && vault.data.configured && (
        <>
          <p className="mono small">{vault.data.vault}</p>
          {info.status === 'ready' && info.data !== null && (
            <p className="muted small">{describeVault(info.data)}</p>
          )}
          <div className="tiles">
            {(
              [
                ['discussing', 'Discussing'],
                ['ready_uncompiled', 'Not compiled'],
                ['in_progress', 'In progress'],
                ['awaiting_review', 'In review'],
              ] as const
            ).map(([key, label]) => (
              <div key={key} className="tile count">
                <span className="tile-value">
                  {vaultCounts(vault.data.configured ? vault.data.categories : [])[key] ?? 0}
                </span>
                <span className="tile-label">{label}</span>
              </div>
            ))}
          </div>
        </>
      )}
    </section>
  )
}

// The pipelines: how many there are, how the runs of the week went, and the
// latest ones.
function PipelinesSummary({
  runs,
  count,
  now,
  onOpen,
  handle,
}: {
  runs: LoadState<ExecutionSummary[]>
  count: LoadState<number>
  now: Date
  onOpen: (page: Page) => void
  handle?: ReactNode
}) {
  return (
    <section className="card" aria-label="Pipelines">
      <div className="card-head">
        {handle}
        <h2 className="card-title">Pipelines</h2>
      </div>
      {count.status === 'ready' && (
        <p className="muted small">
          {count.data} {count.data === 1 ? 'pipeline' : 'pipelines'} defined · runs of the last 7
          days
        </p>
      )}
      {runs.status === 'loading' && <p className="muted">Looking…</p>}
      {runs.status === 'failed' && <p className="muted">The runs could not be read.</p>}
      {runs.status === 'ready' && (
        <>
          <div className="tiles" aria-label="The last 7 days">
            {(() => {
              const c = runCounts(runs.data, now)
              return (
                [
                  ['completed', c.completed, 'good'],
                  ['failed', c.failed, 'bad'],
                  ['interrupted', c.interrupted, 'bad'],
                  ['running', c.running, 'plain'],
                ] as const
              ).map(([label, value, tone]) => (
                <div key={label} className="tile" data-tone={value > 0 ? tone : 'plain'}>
                  <span className="tile-value">{value}</span>
                  <span className="tile-label">{label}</span>
                </div>
              ))
            })()}
          </div>
          {recentRuns(runs.data, 5).length > 0 && (
            <ul className="attention-list">
              {recentRuns(runs.data, 5).map((run) => (
                <li key={run.id}>
                  <button
                    className="attention-item attention-link run-row"
                    onClick={() => onOpen({ kind: 'execution', id: run.id })}
                  >
                    <span className="attention-label">{run.pipeline ?? 'unknown pipeline'}</span>
                    <StatusBadge status={run.status} />
                  </button>
                </li>
              ))}
            </ul>
          )}
          {runs.data.length === 0 && <p className="muted small">No runs yet.</p>}
        </>
      )}
    </section>
  )
}

// The graphs this machine has local files for: choosing one opens the search of it.
function GraphSummary({ onOpen, handle }: { onOpen: (page: Page) => void; handle?: ReactNode }) {
  const loadGraphs = useCallback(() => listGraphs(transport), [])
  const graphs = useLoad(loadGraphs, REFRESH_MS)
  return (
    <section className="card" aria-label="Code graph">
      <div className="card-head">
        {handle}
        <h2 className="card-title">Code graph</h2>
      </div>
      {graphs.state.status === 'loading' && <p className="muted">Looking…</p>}
      {graphs.state.status === 'failed' && <p className="muted">The graphs could not be read.</p>}
      {graphs.state.status === 'ready' && graphs.state.data.length === 0 && (
        <p className="muted small">
          No graph has local files yet. Build one in a repository with the{' '}
          <code>/synapse-init</code> skill.
        </p>
      )}
      {graphs.state.status === 'ready' && graphs.state.data.length > 0 && (
        <>
          <p className="muted small">
            Search the symbols, files and nodes of {graphs.state.data.length}{' '}
            {graphs.state.data.length === 1 ? 'graph' : 'graphs'}
          </p>
          <div className="chips">
            {graphs.state.data.map((graph) => (
              <button
                key={graph.namespace}
                className="chip-plain chip-button"
                onClick={() => {
                  remember(graph.namespace)
                  onOpen({ kind: 'graph' })
                }}
              >
                {graph.namespace}
              </button>
            ))}
          </div>
        </>
      )}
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
  const running = runs.status === 'ready' ? runs.data.filter((r) => r.status === 'running') : []
  const rows = sessionRows(terminals, running)
  if (running.length === 0 && rows.length === 0) return null
  return (
    <section className="card" aria-label="Running now">
      <h2 className="card-title">Running now</h2>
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
  const loadVault = useCallback(() => loadVaultAttention(transport), [])
  const loadRuns = useCallback(() => listExecutions(transport), [])
  const loadHarnesses = useCallback(async () => (await transport.getIntegrations()).harnesses, [])
  const loadCount = useCallback(
    async () => (await listDefinitions(transport)).filter((d) => d.kind === 'pipeline').length,
    [],
  )
  const vault = useLoad(loadVault, REFRESH_MS)
  const runs = useLoad(loadRuns, REFRESH_MS)
  const harnesses = useLoad(loadHarnesses, REFRESH_MS)
  const count = useLoad(loadCount, REFRESH_MS)
  // The graphs that have a repository saved are checked against it, which reads
  // every file they cover, so it is done less often than the rest.
  const repos = config.status === 'ready' ? config.config.graphRepos : null
  const loadGraphLines = useCallback(async (): Promise<GraphLine[]> => {
    const lines: GraphLine[] = []
    for (const namespace of Object.keys(repos ?? {})) {
      try {
        const line = healthLine(namespace, await transport.graphHealth(namespace))
        if (line !== null) lines.push({ namespace, line })
      } catch {
        // A graph that cannot be read is not a line; its own page says why.
      }
    }
    return lines
  }, [repos])
  const graphLines = useLoad(loadGraphLines, 120_000)

  const homeCards = useHomeCards()
  const refreshHours = config.status === 'ready' ? config.config.homeRefreshHours : 2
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
  const grid = useRef<HTMLDivElement>(null)
  // The card moved with the keys, whose handle gets focus back once the move is drawn: a move to
  // the other column draws a new handle, and the old one is gone.
  const focusAfterMove = useRef<string | null>(null)
  useLayoutEffect(() => {
    const id = focusAfterMove.current
    if (id === null) return
    focusAfterMove.current = null
    grid.current
      ?.querySelector<HTMLButtonElement>(
        `.home-slot[data-card="${CSS.escape(id)}"] .home-card-handle`,
      )
      ?.focus()
  })
  const drag = useColumnDrag({
    grid,
    columnSelector: '.home-column',
    itemSelector: '.home-slot',
    columns: layout,
    onMove: (id, column, index) => saveLayout(moveCard(layout, id, column, index)),
  })

  const now = new Date()
  const inputs: AttentionInputs = {
    config:
      config.status === 'ready'
        ? { status: 'ready', data: config.config }
        : config.status === 'loading'
          ? { status: 'loading' }
          : { status: 'failed', error: config.error },
    vault: asSource(vault.state),
    runs: asSource(runs.state),
    integrations: asSource(harnesses.state),
    graphs: repos === null ? { status: 'loading' } : asSource(graphLines.state),
    now,
  }

  function refresh() {
    vault.reload()
    runs.reload()
    harnesses.reload()
    count.reload()
    graphLines.reload()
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
    switch (id) {
      case 'needs-attention':
        return (
          <NeedsAttention
            inputs={inputs}
            onRefresh={refresh}
            onOpen={onOpen}
            handle={handleOf(id, 'Needs attention')}
          />
        )
      case 'continue':
        return <Continue onOpen={onOpen} handle={handleOf(id, 'Continue where you left off')} />
      case 'vault':
        return <VaultSummary vault={vault.state} onOpen={onOpen} handle={handleOf(id, 'Vault')} />
      case 'pipelines':
        return (
          <PipelinesSummary
            runs={runs.state}
            count={count.state}
            now={now}
            onOpen={onOpen}
            handle={handleOf(id, 'Pipelines')}
          />
        )
      case 'code-graph':
        return <GraphSummary onOpen={onOpen} handle={handleOf(id, 'Code graph')} />
    }
    const view = homeCards.cards.find((candidate) => candidate.card.id === id)
    if (view === undefined) return null
    return (
      <PipelineResultCard
        view={view}
        refreshHours={refreshHours}
        now={now}
        onRefresh={() => void homeCards.refresh(view.card).catch(() => undefined)}
        onOpen={onOpen}
        handle={handleOf(id, view.card.title)}
      />
    )
  }

  return (
    <div className="page home">
      <header className="home-head">
        <h1 className="page-title">Home</h1>
        <QuickActions onOpen={onOpen} onStartTerminal={onStartTerminal} />
      </header>
      <SetupCheckCard onOpen={onOpen} onStartTerminal={onStartTerminal} />
      <RunningNow
        runs={runs.state}
        terminals={terminals}
        onOpen={onOpen}
        onSelectTerminal={onSelectTerminal}
      />
      <div className="home-grid" ref={grid}>
        {(['left', 'right'] as const).map((column) => (
          <div key={column} className="home-column">
            {layout[column].map((id, index) => {
              const card = cardOf(id)
              if (card === null) return null
              const dragged = drag.dragging === id
              return (
                <div
                  key={id}
                  className="home-slot"
                  data-card={id}
                  data-dragging={dragged ? '' : undefined}
                  data-drop={drag.markOf(column, index)}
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
        ))}
      </div>
    </div>
  )
}
