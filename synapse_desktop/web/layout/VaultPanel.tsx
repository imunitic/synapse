import { useCallback, useState, type Dispatch } from 'react'
import {
  buildTree,
  listNotes,
  searchTiered,
  titleOf,
  type TieredHits,
  type TreeFolder,
} from '../domain/notes.ts'
import { transport } from '../transport/index.ts'
import { ChevronIcon, FolderIcon, NoteIcon, PlusIcon, RefreshIcon } from '../components/icons.tsx'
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
}: {
  folder: TreeFolder
  depth: number
  open: ReadonlySet<string>
  toggle: (path: string) => void
  active: string | null
  onOpen: (path: string) => void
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
            />
          )}
        </div>
      ))}
      {folder.notes.map((note) => (
        <button
          key={note.path}
          className="tree-item"
          style={indent}
          aria-current={active === note.path ? 'true' : undefined}
          onClick={() => onOpen(note.path)}
        >
          <span className="tree-spacer" aria-hidden="true" />
          <NoteIcon />
          <span className="tree-name">{note.name}</span>
        </button>
      ))}
    </>
  )
}

// The vault's notes as a tree of folders and a search over their text, its views and reports, or
// its note schemas.
export function VaultPanel({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const loadAll = useCallback(() => listNotes(transport), [])
  // Read again when a note has been written.
  const { state: notes, reload } = useLoad(loadAll, undefined, state.reloadToken)
  useWatch('vault', reload)
  const [open, setOpen] = useState<ReadonlySet<string>>(new Set())
  const [draft, setDraft] = useState('')
  const [query, setQuery] = useState('')
  const [hits, setHits] = useState<
    | { status: 'idle' }
    | { status: 'busy' }
    | { status: 'ready'; data: TieredHits }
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

  async function search(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    const text = draft.trim()
    setQuery(text)
    if (text === '') {
      setHits({ status: 'idle' })
      return
    }
    setHits({ status: 'busy' })
    try {
      setHits({ status: 'ready', data: await searchTiered(transport, text) })
    } catch (error) {
      setHits({ status: 'failed', error: String(error) })
    }
  }

  function hitButton(path: string) {
    return (
      <button
        key={path}
        className="list-item"
        aria-current={active === path ? 'true' : undefined}
        onClick={() => openNote(path)}
      >
        <span className="list-name">{titleOf(path)}</span>
        <span className="muted small">{path}</span>
      </button>
    )
  }

  const tree = notes.status === 'ready' ? buildTree(notes.data) : null
  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Vault</h2>
        <div className="row">
          <button className="icon-button" aria-label="Refresh the notes" onClick={reload}>
            <RefreshIcon />
          </button>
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
          <form className="panel-search" role="search" onSubmit={(event) => void search(event)}>
            <input
              type="search"
              aria-label="Search the notes"
              placeholder="Search the notes"
              value={draft}
              onChange={(event) => {
                setDraft(event.target.value)
                if (event.target.value.trim() === '') {
                  setQuery('')
                  setHits({ status: 'idle' })
                }
              }}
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
              {hits.status === 'ready' &&
                hits.data.exact.length === 0 &&
                hits.data.related.length === 0 && (
                  <p className="panel-empty">No note has those words.</p>
                )}
              {hits.status === 'ready' && hits.data.exact.length > 0 && (
                <section aria-label="Exact matches">
                  <h3 className="panel-subtitle search-group">Exact matches</h3>
                  {hits.data.exact.map(hitButton)}
                </section>
              )}
              {hits.status === 'ready' && hits.data.related.length > 0 && (
                <section aria-label="Related notes">
                  {/* Without exact matches the list is just the results, as it always was. */}
                  {hits.data.exact.length > 0 && (
                    <h3 className="panel-subtitle search-group">Related</h3>
                  )}
                  {hits.data.related.map(hitButton)}
                </section>
              )}
            </div>
          ) : (
            <div className="tree" aria-label="Notes">
              {notes.status === 'loading' && <p className="panel-empty">Loading…</p>}
              {notes.status === 'failed' && (
                <p className="panel-empty" role="alert">
                  {notes.error.includes('no vault') ? 'No vault is chosen.' : notes.error}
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
                />
              )}
            </div>
          )}
        </>
      )}
    </>
  )
}
