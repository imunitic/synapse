// The views and reports as the vault panel lists them.

import { useCallback, useEffect, useRef, useState, type Dispatch } from 'react'
import { PlusIcon } from '../components/icons.tsx'
import {
  listReports,
  listViews,
  vaultErrorText,
  type ReportDefinition,
  type ViewDefinition,
  type ViewKind,
} from '../domain/views.ts'
import { transport } from '../transport/index.ts'
import { pageId, type Action, type ShellState } from '../state/state.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

async function loadAll(): Promise<{ reports: ReportDefinition[]; views: ViewDefinition[] }> {
  const [reports, views] = await Promise.all([listReports(transport), listViews(transport)])
  return { reports, views }
}

function Entry({
  kind,
  item,
  activeId,
  dispatch,
}: {
  kind: ViewKind
  item: ViewDefinition | ReportDefinition
  activeId: string | null
  dispatch: Dispatch<Action>
}) {
  const page = { kind, id: item.id }
  return (
    <button
      className="list-item"
      aria-current={activeId === pageId(page) ? 'true' : undefined}
      onClick={() => dispatch({ type: 'openPage', page })}
    >
      <span className="list-line">
        <span className="list-name">{item.id}</span>
        <span className="badge">{item.shipped ? 'shipped' : 'vault'}</span>
      </span>
      {item.description !== '' && (
        <span className="muted small list-name-one-line" title={item.description}>
          {item.description}
        </span>
      )}
    </button>
  )
}

// The reports of the vault, then its views, each with what it is for and whether it is shipped
// with Synapse or written in the vault.
export function ViewsList({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const load = useCallback(loadAll, [])
  // Read again when a definition in the vault has been written.
  const { state: lists, reload } = useLoad(load, undefined, state.reloadToken)
  useWatch('vault', reload)

  if (lists.status === 'loading') return <p className="panel-empty">Loading…</p>
  if (lists.status === 'failed') {
    return (
      <p className="panel-empty" role="alert">
        {vaultErrorText(lists.error)}
      </p>
    )
  }
  const { reports, views } = lists.data
  return (
    <div className="list views-list" aria-label="Views">
      {reports.length > 0 && (
        <section aria-label="Reports">
          <h3 className="panel-subtitle search-group">Reports</h3>
          {reports.map((item) => (
            <Entry
              key={item.id}
              kind="report"
              item={item}
              activeId={state.activeId}
              dispatch={dispatch}
            />
          ))}
        </section>
      )}
      {views.length > 0 && (
        <section aria-label="Views of the vault">
          <h3 className="panel-subtitle search-group">Views</h3>
          {views.map((item) => (
            <Entry
              key={item.id}
              kind="view"
              item={item}
              activeId={state.activeId}
              dispatch={dispatch}
            />
          ))}
        </section>
      )}
      {reports.length === 0 && views.length === 0 && (
        <p className="panel-empty">The vault has no views or reports.</p>
      )}
    </div>
  )
}

// The + of the vault panel while it shows views: a small menu with New view and New report. It
// closes on a choice, on Escape and on a click anywhere else.
export function NewViewMenu({ dispatch }: { dispatch: Dispatch<Action> }) {
  const [open, setOpen] = useState(false)
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (!open) return
    const close = (event: MouseEvent) => {
      if (!box.current?.contains(event.target as Node)) setOpen(false)
    }
    const escape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false)
    }
    document.addEventListener('mousedown', close)
    document.addEventListener('keydown', escape)
    return () => {
      document.removeEventListener('mousedown', close)
      document.removeEventListener('keydown', escape)
    }
  }, [open])
  const create = (view: ViewKind) => {
    setOpen(false)
    dispatch({ type: 'openPage', page: { kind: 'new-view', view } })
  }
  return (
    <div className="header-menu" ref={box}>
      <button
        className="icon-button"
        aria-label="New view or report"
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={() => setOpen((was) => !was)}
      >
        <PlusIcon />
      </button>
      {open && (
        <div className="header-menu-items" role="menu" aria-label="New">
          <button role="menuitem" onClick={() => create('view')}>
            New view
          </button>
          <button role="menuitem" onClick={() => create('report')}>
            New report
          </button>
        </div>
      )}
    </div>
  )
}
