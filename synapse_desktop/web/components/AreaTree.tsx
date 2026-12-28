// The code index of one repository as a tree: its areas, their sub-areas or clusters, and the files
// of a cluster. Opened and walked with the mouse or the arrow keys and Enter.

import { useEffect, useId, useRef, useState, type KeyboardEvent, type ReactNode } from 'react'
import { baseName } from '../domain/changes.ts'
import type { AreaNode, AskTarget, ClusterNode, CodeNode, FileNode } from '../domain/code-index.ts'
import { nodeId, TOP, visibleRows, type AreaTreeView } from '../state/useAreaTree.ts'

// What the rows of one repository do, in the tree and in the results of a search.
export interface RowActions {
  // Shows a file over the window, at a line; `row` is the row it was chosen in.
  onOpenFile: (row: string, path: string, line: number | null) => void
  // Why the file last chosen is not shown, and the row that says so.
  refused: { row: string; why: string } | null
  // Puts a question about it into the agent's prompt; null where no agent runs.
  onAsk: ((target: AskTarget) => void) | null
}

// A row with its button to ask the agent about it, and below it why its file is not shown.
export function ActionRow({
  id,
  name,
  target,
  actions: { onAsk, refused },
  tabIndex,
  children,
}: {
  id: string
  name: string
  target: AskTarget
  actions: RowActions
  // Of the button.
  tabIndex?: number
  children: ReactNode
}) {
  return (
    <>
      <div className="action-row">
        {children}
        <button
          className="secondary ask-agent"
          aria-label={`Ask the agent about ${name}`}
          title={onAsk === null ? 'No agent runs in this terminal.' : undefined}
          disabled={onAsk === null}
          tabIndex={tabIndex}
          onClick={() => onAsk?.(target)}
        >
          Ask the agent
        </button>
      </div>
      {refused?.row === id && (
        <p className="area-note small" role="alert">
          {refused.why}
        </p>
      )}
    </>
  )
}

function counted(count: number, what: string): string {
  return `${count} ${what}${count === 1 ? '' : 's'}`
}

function countsOf(node: AreaNode | ClusterNode): string {
  const files = counted(node.file_count, 'file')
  return node.kind === 'area' ? `${counted(node.cluster_count, 'cluster')}, ${files}` : files
}

// What an open area or cluster starts with and uses, null when the index knows neither.
function detailsOf(node: AreaNode | ClusterNode): string | null {
  const parts = [
    ...(node.entry_symbols.length > 0 ? [`Entry symbols: ${node.entry_symbols.join(', ')}`] : []),
    // The top folder has an empty key.
    ...(node.uses.length > 0
      ? [`Uses: ${node.uses.map((key) => (key === '' ? '(root)' : key)).join(', ')}`]
      : []),
  ]
  return parts.length === 0 ? null : parts.join(' · ')
}

// The row of an area or a cluster. In the results of a search, which do not open, `open` is null.
export function GroupRow({
  node,
  open,
  nameId,
}: {
  node: AreaNode | ClusterNode
  open: boolean | null
  nameId: string
}) {
  const words = node.words.join(', ')
  const details = open === true ? detailsOf(node) : null
  return (
    <>
      <span className="area-line">
        {open !== null && <span aria-hidden="true">{open ? '▾' : '▸'}</span>}
        <strong id={nameId} className="area-name">
          {node.name}
        </strong>
        {node.folder !== '' && (
          <span className="area-folder muted small" title={node.folder}>
            {node.folder}
          </span>
        )}
        <span className="area-counts muted small">{countsOf(node)}</span>
      </span>
      {words !== '' && (
        <span className="area-more muted small" title={words}>
          {words}
        </span>
      )}
      {details !== null && (
        <span className="area-more small" title={details}>
          {details}
        </span>
      )}
    </>
  )
}

function FileRow({ node, nameId }: { node: FileNode; nameId: string }) {
  const name = baseName(node.path)
  return (
    <span className="area-line" title={node.path}>
      <span id={nameId} className="area-name">
        {name}
      </span>
      <span className="area-folder muted small">{node.path.slice(0, -name.length - 1)}</span>
      {node.readFirst && <span className="area-counts muted small">read first</span>}
    </span>
  )
}

interface Shared {
  view: AreaTreeView
  actions: RowActions
  // The row that Tab goes to.
  current: string | undefined
}

function TreeItem({ node, depth, shared }: { node: CodeNode; depth: number; shared: Shared }) {
  const nameId = useId()
  const { view, actions, current } = shared
  const id = nodeId(node)
  const open = node.kind !== 'file' && view.tree.open.has(id)
  return (
    <li
      role="treeitem"
      data-id={id}
      aria-level={depth}
      aria-labelledby={nameId}
      aria-expanded={node.kind === 'file' ? undefined : open}
      tabIndex={id === current ? 0 : -1}
    >
      <ActionRow
        id={id}
        name={node.kind === 'file' ? node.path : node.name}
        target={node}
        actions={actions}
        // Tab reaches only the button of the row it is on.
        tabIndex={id === current ? 0 : -1}
      >
        <div
          className="area-row"
          style={{ paddingLeft: 6 + (depth - 1) * 14 }}
          onClick={() =>
            node.kind === 'file' ? actions.onOpenFile(id, node.path, null) : view.onToggle(id)
          }
        >
          {node.kind === 'file' ? (
            <FileRow node={node} nameId={nameId} />
          ) : (
            <GroupRow node={node} open={open} nameId={nameId} />
          )}
        </div>
      </ActionRow>
      {open && (
        <ul role="group">
          <LevelRows id={id} depth={depth + 1} shared={shared} />
        </ul>
      )}
    </li>
  )
}

// The rows under a row, or that they are being read or could not be.
function LevelRows({ id, depth, shared }: { id: string; depth: number; shared: Shared }) {
  const level = shared.view.tree.levels.get(id)
  if (level !== undefined && 'nodes' in level) {
    return level.nodes.map((node) => (
      <TreeItem key={nodeId(node)} node={node} depth={depth} shared={shared} />
    ))
  }
  return (
    <li role="none" className="area-note" style={{ paddingLeft: 6 + (depth - 1) * 14 }}>
      <LevelNote error={level?.error ?? null} onRetry={() => shared.view.onRetry(id)} />
    </li>
  )
}

function LevelNote({ error, onRetry }: { error: string | null; onRetry: () => void }) {
  if (error === null) {
    return (
      <span className="muted" role="status">
        Reading…
      </span>
    )
  }
  return (
    <>
      <span role="alert">{error}</span>{' '}
      <button className="secondary" onClick={onRetry}>
        Read again
      </button>
    </>
  )
}

// The areas and clusters of a code index as a tree, worked with the mouse or the keyboard.
export function AreaTree({
  label,
  view,
  actions,
}: {
  label: string
  view: AreaTreeView
  actions: RowActions
}) {
  const list = useRef<HTMLUListElement>(null)
  const [focused, setFocused] = useState<string | null>(null)
  const { tree, onToggle, onRetry, onRevealed } = view

  const { revealed } = tree
  useEffect(() => {
    if (revealed === null) return
    const row = list.current?.querySelector<HTMLElement>(`[data-id="${CSS.escape(revealed)}"]`)
    // Not there while the levels above it are being read.
    if (row == null) return
    row.focus({ preventScroll: true })
    row.querySelector('.area-row')?.scrollIntoView({ block: 'center' })
    onRevealed()
  }, [revealed, tree, onRevealed])

  const top = tree.levels.get(TOP)
  if (top === undefined || 'error' in top) {
    return (
      <div className="area-note">
        <LevelNote error={top?.error ?? null} onRetry={() => onRetry(TOP)} />
      </div>
    )
  }

  const rows = visibleRows(tree)
  const current = (rows.find((row) => row.id === focused) ?? rows[0])?.id

  const focus = (id: string | undefined) => {
    if (id === undefined) return
    list.current?.querySelector<HTMLElement>(`[data-id="${CSS.escape(id)}"]`)?.focus()
  }

  const handleKeyDown = (event: KeyboardEvent) => {
    // The keys of a button inside a row are its own.
    const id = (event.target as HTMLElement).dataset.id
    const at = rows.findIndex((row) => row.id === id)
    const row = rows[at]
    if (row === undefined || event.altKey || event.ctrlKey || event.metaKey) return
    const opens = row.node.kind !== 'file'
    const open = tree.open.has(row.id)
    switch (event.key) {
      case 'ArrowDown':
        focus(rows[at + 1]?.id)
        break
      case 'ArrowUp':
        focus(rows[at - 1]?.id)
        break
      case 'Home':
        focus(rows[0]?.id)
        break
      case 'End':
        focus(rows.at(-1)?.id)
        break
      case 'ArrowRight':
        if (opens && !open) onToggle(row.id)
        else if (rows[at + 1]?.parent === row.id) focus(rows[at + 1]?.id)
        break
      case 'ArrowLeft':
        if (opens && open) onToggle(row.id)
        else if (row.parent !== TOP) focus(row.parent)
        break
      case 'Enter':
        if (row.node.kind === 'file') actions.onOpenFile(row.id, row.node.path, null)
        else onToggle(row.id)
        break
      default:
        return
    }
    event.preventDefault()
  }

  return (
    <ul
      ref={list}
      className="area-tree"
      role="tree"
      aria-label={label}
      onKeyDown={handleKeyDown}
      onFocus={(event) => {
        const { id } = event.target.dataset
        if (id !== undefined) setFocused(id)
      }}
    >
      <LevelRows id={TOP} depth={1} shared={{ view, actions, current }} />
    </ul>
  )
}
