// The side panel of the vault.

import { useCallback, useEffect, useRef, useState, type Dispatch } from 'react'
import {
  buildTree,
  detailsLine,
  listNoteDetails,
  searchGroups,
  titleOf,
  type NoteRow,
  type SearchGroups,
  type TreeFolder,
  type TreeSort,
} from '../domain/notes.ts'
import { readTreeSort, writeTreeSort } from '../domain/tree-sort.ts'
import { vaultErrorText } from '../domain/views.ts'
import { transport } from '../transport/index.ts'
import {
  ArrowDownIcon,
  ArrowUpIcon,
  ChevronIcon,
  FolderIcon,
  NoteIcon,
  PlusIcon,
} from '../components/icons.tsx'
import { RefreshButton } from '../components/RefreshButton.tsx'
import type { Action, ShellState } from '../state/state.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'
import { NewSchemaButton, SchemasList } from './SchemasList.tsx'
import { NewViewMenu, ViewsList } from './ViewsList.tsx'

function Folder({
  folder,
  depth,
  open,
  toggle,
  active,
  onOpen,
  now,
}: {
  folder: TreeFolder
  depth: number
  open: ReadonlySet<string>
  toggle: (path: string) => void
  active: string | null
  onOpen: (path: string) => void
  now: Date
}) {
  const indent = { paddingLeft: 8 + depth * 14 }
  return (
    <>
      {folder.folders.map((child) => (
        <div key={child.path}>
          <button
            className="tree-item tree-folder"
            style={indent}
            aria-expanded={open.has(child.path)}
            onClick={() => toggle(child.path)}
          >
            <ChevronIcon open={open.has(child.path)} />
            <FolderIcon open={open.has(child.path)} />
            <span className="tree-name">{child.name}</span>
          </button>
          {open.has(child.path) && (
            <Folder
              folder={child}
              depth={depth + 1}
              open={open}
              toggle={toggle}
              active={active}
              onOpen={onOpen}
              now={now}
            />
          )}
        </div>
      ))}
      {folder.notes.map((note) => {
        const line = detailsLine(note.details, now)
        return (
          <button
            key={note.path}
            className="tree-item"
            style={indent}
            aria-current={active === note.path ? 'true' : undefined}
            onClick={() => onOpen(note.path)}
          >
            <span className="tree-spacer" aria-hidden="true" />
            <NoteIcon />
            {line === null ? (
              <span className="tree-name">{note.name}</span>
            ) : (
              <span className="tree-text">
                <span className="tree-name">{note.name}</span>
                <span className="tree-details" title={note.details.updated ?? undefined}>
                  {line}
                </span>
              </span>
            )}
          </button>
        )
      })}
    </>
  )
}

// The three groups of a search: id matches, exact matches and related notes. A group that is
// empty is hidden; a search that failed shows its error in its group's place.
function SearchResults({
  groups,
  hit,
}: {
  groups: SearchGroups
  hit: (path: string) => React.ReactNode
}) {
  const { id, exact, related, exactError, relatedError } = groups
  const showExact = exact.length > 0 || exactError !== null
  const showRelated = related.length > 0 || relatedError !== null
  // With only related notes the list is just the results, without headings.
  const headings = id.length > 0 || showExact
  return (
    <>
      {id.length === 0 && !showExact && !showRelated && (
        <p className="panel-empty">No note matches.</p>
      )}
      {id.length > 0 && (
        <section aria-label="Id matches">
          <h3 className="panel-subtitle search-group">Id matches</h3>
          {id.map(hit)}
        </section>
      )}
      {showExact && (
        <section aria-label="Exact matches">
          <h3 className="panel-subtitle search-group">Exact matches</h3>
          {exactError !== null ? (
            <p className="panel-empty" role="alert">
              {exactError}
            </p>
          ) : (
            exact.map(hit)
          )}
        </section>
      )}
      {showRelated && (
        <section aria-label="Related notes">
          {headings && <h3 className="panel-subtitle search-group">Related</h3>}
          {relatedError !== null ? (
            <p className="panel-empty" role="alert">
              {relatedError}
            </p>
          ) : (
            related.map(hit)
          )}
        </section>
      )}
    </>
  )
}

// The order of the notes in the tree as words: what the direction button says it shows now.
function directionName(sort: TreeSort): string {
  if (sort.key === 'updated') return sort.descending ? 'Newest first' : 'Oldest first'
  return sort.descending ? 'Z to A' : 'A to Z'
}

// Name or Updated, each starting in its usual order (A to Z, newest first), and an arrow that
// turns the order round.
function TreeSortBar({ sort, onSort }: { sort: TreeSort; onSort: (sort: TreeSort) => void }) {
  const direction = directionName(sort)
  return (
    <div className="subtabs tree-sort" role="group" aria-label="Sort the notes">
      <button
        className="subtab"
        aria-pressed={sort.key === 'name'}
        onClick={() => onSort({ key: 'name', descending: false })}
      >
        Name
      </button>
      <button
        className="subtab"
        aria-pressed={sort.key === 'updated'}
        onClick={() => onSort({ key: 'updated', descending: true })}
      >
        Updated
      </button>
      <button
        className="icon-button"
        aria-label={direction}
        title={direction}
        onClick={() => onSort({ ...sort, descending: !sort.descending })}
      >
        {sort.descending ? <ArrowDownIcon /> : <ArrowUpIcon />}
      </button>
    </div>
  )
}

// The vault's notes as a tree of folders and a search over their text, its views and reports, or
// its note schemas.
export function VaultPanel({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const loadAll = useCallback(() => listNoteDetails(transport), [])
  // Read again when a note has been written.
  const { state: notes, reload, reading } = useLoad(loadAll, undefined, state.reloadToken)
  useWatch('vault', reload)
  const [open, setOpen] = useState<ReadonlySet<string>>(new Set())
  const [sort, setSort] = useState<TreeSort>(() => readTreeSort(localStorage))
  const [draft, setDraft] = useState('')
  const [query, setQuery] = useState('')
  const [hits, setHits] = useState<
    | { status: 'idle' }
    | { status: 'busy' }
    | { status: 'ready'; data: SearchGroups }
    | { status: 'failed'; error: string }
  >({ status: 'idle' })
  const active = state.activeId?.startsWith('note:') ? state.activeId.slice(5) : null
  // The views are shown first when the page that opens the panel is a view or a report, and the
  // schemas when it is a schema.
  const [showing, setShowing] = useState<'notes' | 'views' | 'schemas'>(() =>
    state.activeId?.startsWith('view:') === true || state.activeId?.startsWith('report:') === true
      ? 'views'
      : state.activeId?.startsWith('schema:') === true || state.activeId === 'new-schema'
        ? 'schemas'
        : 'notes',
  )

  function openNote(path: string) {
    dispatch({ type: 'openPage', page: { kind: 'note', path } })
  }

  function toggle(path: string) {
    setOpen((current) => {
      const next = new Set(current)
      if (!next.delete(path)) next.add(path)
      return next
    })
  }

  function sortBy(next: TreeSort) {
    setSort(next)
    writeTreeSort(localStorage, next)
  }

  const rows: readonly NoteRow[] = notes.status === 'ready' ? notes.data : []
  const byPath = new Map(rows.map((row) => [row.path, row.details]))
  const now = new Date()

  // The pending search of the text being typed, and the number of the latest search started.
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const latest = useRef(0)
  useEffect(
    () => () => {
      if (timer.current !== null) clearTimeout(timer.current)
    },
    [],
  )

  function cancelPending() {
    if (timer.current !== null) {
      clearTimeout(timer.current)
      timer.current = null
    }
  }

  // Runs the searches for the text; a result that comes back after a newer search started is dropped.
  async function runSearch(raw: string) {
    cancelPending()
    const text = raw.trim()
    const sequence = ++latest.current
    setQuery(text)
    if (text === '') {
      setHits({ status: 'idle' })
      return
    }
    setHits({ status: 'busy' })
    try {
      const data = await searchGroups(transport, text, loadedRows.current)
      if (sequence === latest.current) setHits({ status: 'ready', data })
    } catch (error) {
      if (sequence === latest.current) setHits({ status: 'failed', error: String(error) })
    }
  }

  // The id group is matched over the loaded notes. A search reads them from a ref, because the
  // timer of a search typed before they were read holds the render it was started in; and a search
  // started before they were read, or read again, is run again with them. While a search of newly
  // typed text is pending, that search runs with them instead, so the text is not lost.
  const loaded = notes.status === 'ready' ? notes.data : null
  const loadedRows = useRef<readonly NoteRow[]>([])
  useEffect(() => {
    if (loaded === null) return
    loadedRows.current = loaded
    if (query !== '' && timer.current === null) void runSearch(query)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loaded])

  function search(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    void runSearch(draft)
  }

  function typed(value: string) {
    setDraft(value)
    cancelPending()
    if (value.trim() === '') {
      void runSearch('')
      return
    }
    timer.current = setTimeout(() => void runSearch(value), 300)
  }

  function hitButton(path: string) {
    const details = byPath.get(path)
    const line = details === undefined ? null : detailsLine(details, now)
    return (
      <button
        key={path}
        className="list-item"
        title={path}
        aria-current={active === path ? 'true' : undefined}
        onClick={() => openNote(path)}
      >
        <span className="list-name">{titleOf(path)}</span>
        {line !== null && <span className="muted small">{line}</span>}
      </button>
    )
  }

  const tree = notes.status === 'ready' ? buildTree(rows, sort) : null
  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Vault</h2>
        <div className="row">
          <RefreshButton label="Refresh the notes" onRefresh={reload} busy={reading} />
          {showing === 'views' ? (
            <NewViewMenu dispatch={dispatch} />
          ) : showing === 'schemas' ? (
            <NewSchemaButton dispatch={dispatch} />
          ) : (
            <button
              className="icon-button"
              aria-label="New note"
              onClick={() => dispatch({ type: 'openPage', page: { kind: 'new-note' } })}
            >
              <PlusIcon />
            </button>
          )}
        </div>
      </div>
      <div className="subtabs" role="group" aria-label="Show">
        <button
          className="subtab"
          aria-pressed={showing === 'notes'}
          onClick={() => setShowing('notes')}
        >
          Notes
        </button>
        <button
          className="subtab"
          aria-pressed={showing === 'views'}
          onClick={() => setShowing('views')}
        >
          Views
        </button>
        <button
          className="subtab"
          aria-pressed={showing === 'schemas'}
          onClick={() => setShowing('schemas')}
        >
          Schemas
        </button>
      </div>
      {showing === 'views' ? (
        <ViewsList state={state} dispatch={dispatch} />
      ) : showing === 'schemas' ? (
        <SchemasList state={state} dispatch={dispatch} />
      ) : (
        <>
          <form className="panel-search" role="search" onSubmit={search}>
            <input
              type="search"
              aria-label="Search the notes"
              placeholder="Search the notes"
              value={draft}
              onChange={(event) => typed(event.target.value)}
            />
          </form>
          {query !== '' ? (
            <div className="list" aria-label="Search results">
              {hits.status === 'busy' && <p className="panel-empty">Searching…</p>}
              {hits.status === 'failed' && (
                <p className="panel-empty" role="alert">
                  {hits.error}
                </p>
              )}
              {hits.status === 'ready' && <SearchResults groups={hits.data} hit={hitButton} />}
            </div>
          ) : (
            <>
              <TreeSortBar sort={sort} onSort={sortBy} />
              <div className="tree" aria-label="Notes">
                {notes.status === 'loading' && <p className="panel-empty">Loading…</p>}
                {notes.status === 'failed' && (
                  <p className="panel-empty" role="alert">
                    {vaultErrorText(notes.error)}
                  </p>
                )}
                {tree !== null && notes.status === 'ready' && notes.data.length === 0 && (
                  <p className="panel-empty">The vault has no notes.</p>
                )}
                {tree !== null && (
                  <Folder
                    folder={tree}
                    depth={0}
                    open={open}
                    toggle={toggle}
                    active={active}
                    onOpen={openNote}
                    now={now}
                  />
                )}
              </div>
            </>
          )}
        </>
      )}
    </>
  )
}
