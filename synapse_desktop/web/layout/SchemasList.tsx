// The schemas as the vault panel lists them.

import { useCallback, type Dispatch } from 'react'
import { PlusIcon } from '../components/icons.tsx'
import { isShipped, listSchemas, type ListedSchema } from '../domain/schemas.ts'
import { vaultErrorText } from '../domain/views.ts'
import { transport } from '../transport/index.ts'
import { pageId, type Action, type ShellState } from '../state/state.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

// A schema id `{kind}/v{n}` as its kind and its version; an id of another shape is all kind.
export function kindAndVersion(id: string): { kind: string; version: string } {
  const at = id.lastIndexOf('/')
  return at < 0 ? { kind: id, version: '' } : { kind: id.slice(0, at), version: id.slice(at + 1) }
}

function notesCount(count: number): string {
  return count === 1 ? '1 note' : `${count} notes`
}

function Entry({
  item,
  activeId,
  dispatch,
}: {
  item: ListedSchema
  activeId: string | null
  dispatch: Dispatch<Action>
}) {
  const page = { kind: 'schema', id: item.id } as const
  const { kind, version } = kindAndVersion(item.id)
  return (
    <button
      className="list-item"
      aria-current={activeId === pageId(page) ? 'true' : undefined}
      onClick={() => dispatch({ type: 'openPage', page })}
    >
      <span className="list-line">
        <span className="list-name">{kind}</span>
        <span className="muted small">{version}</span>
        <span className="badge">{isShipped(item) ? 'shipped' : 'vault'}</span>
        {item.overridden && <span className="badge">overridden</span>}
      </span>
      <span className="muted small">{notesCount(item.notes)}</span>
      {item.problem !== null && (
        <span className="error small list-name-one-line" title={item.problem}>
          {item.problem}
        </span>
      )}
    </button>
  )
}

// The note schemas: the vault's own and the ones shipped with Synapse, each with its kind, its
// version, where it comes from and how many notes declare it.
export function SchemasList({
  state,
  dispatch,
}: {
  state: ShellState
  dispatch: Dispatch<Action>
}) {
  const load = useCallback(() => listSchemas(transport), [])
  // Read again when the vault has been written.
  const { state: schemas, reload } = useLoad(load, undefined, state.reloadToken)
  useWatch('vault', reload)

  if (schemas.status === 'loading') return <p className="panel-empty">Loading…</p>
  if (schemas.status === 'failed') {
    return (
      <p className="panel-empty" role="alert">
        {vaultErrorText(schemas.error)}
      </p>
    )
  }
  return (
    <div className="list" aria-label="Schemas">
      {schemas.data.length === 0 && <p className="panel-empty">There are no schemas.</p>}
      {schemas.data.map((item) => (
        <Entry
          key={`${item.source}:${item.id}`}
          item={item}
          activeId={state.activeId}
          dispatch={dispatch}
        />
      ))}
    </div>
  )
}

// The + of the vault panel while it shows schemas.
export function NewSchemaButton({ dispatch }: { dispatch: Dispatch<Action> }) {
  return (
    <button
      className="icon-button"
      aria-label="New schema"
      onClick={() => dispatch({ type: 'openPage', page: { kind: 'new-schema' } })}
    >
      <PlusIcon />
    </button>
  )
}
