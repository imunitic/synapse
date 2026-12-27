// The area tree of the repository chosen in the Code tab: the levels read so far and what is open.
// Both are kept for each repository while the sidebar is there. A level is read when it is first
// seen open, and again when the repository's index has changed; until then what was read stays.

import { useCallback, useEffect, useRef, useState } from 'react'
import type { CodeIndexState } from '../../shared/transport.ts'
import {
  loadChildren,
  loadMap,
  type AreaNode,
  type ClusterNode,
  type CodeNode,
} from '../domain/code-index.ts'
import { transport } from '../transport/index.ts'

// The rows of one level, or why it could not be read. `reading` is the reading of the index, counted
// from 0, that it is from.
export type Level = { reading: number } & ({ nodes: CodeNode[] } | { error: string })

// The code index tree of one repository as far as it is read and opened.
export interface AreaTreeState {
  reading: number
  // By the id of the row they are under, TOP for the top level; none while one is first read.
  levels: ReadonlyMap<string, Level>
  open: ReadonlySet<string>
  // The row to go to as soon as it can be seen.
  revealed: string | null
}

// The tree with what can be done to it.
export interface AreaTreeView {
  tree: AreaTreeState
  onToggle: (id: string) => void
  // Reads a level again that could not be read.
  onRetry: (id: string) => void
  // The row to go to has been gone to.
  onRevealed: () => void
}

// The id of the level that is under no row.
export const TOP = ''

// The id of a row.
export function nodeId(node: CodeNode): string {
  return `${node.kind}:${node.kind === 'file' ? node.path : node.key}`
}

// A row of the tree.
export interface AreaRow {
  id: string
  node: CodeNode
  // The id of the row it is under, TOP at the top level.
  parent: string
}

// The rows that can be seen, from the top down.
export function visibleRows(tree: AreaTreeState, parent = TOP): AreaRow[] {
  const level = tree.levels.get(parent)
  if (level === undefined || !('nodes' in level)) return []
  return level.nodes.flatMap((node) => {
    const id = nodeId(node)
    return [{ id, node, parent }, ...(tree.open.has(id) ? visibleRows(tree, id) : [])]
  })
}

const EMPTY: AreaTreeState = { reading: 0, levels: new Map(), open: new Set(), revealed: null }

type Trees = Readonly<Record<string, AreaTreeState>>

function changed(
  trees: Trees,
  root: string,
  change: (tree: AreaTreeState) => AreaTreeState,
): Trees {
  return { ...trees, [root]: change(trees[root] ?? EMPTY) }
}

const readAnew = (tree: AreaTreeState): AreaTreeState => ({ ...tree, reading: tree.reading + 1 })

// Whether an index is another one than when its state was last read: of another branch, or built
// since.
function isNewIndex(before: CodeIndexState, now: CodeIndexState): boolean {
  // An agent's hooks refresh an index too, which may leave it `current` in both.
  if (before.namespace !== now.namespace || before.stamp !== now.stamp) return true
  if (before.state === now.state) return false
  return now.state === 'current' || before.state === 'running'
}

// `indexes` are the states of the repositories in the folder bar, null while they are not known;
// `chosen` is the folder of the one to show, null while the tree is not shown.
export function useAreaTree(
  indexes: readonly CodeIndexState[] | null,
  chosen: string | null,
): {
  view: AreaTreeView | null
  readAgain: () => void
  // Opens an area or a cluster of the repository with this top folder, and the areas above it, whose
  // keys these are, and goes to its row.
  reveal: (root: string, above: readonly string[], node: AreaNode | ClusterNode) => void
} {
  // By the top folder of the repository.
  const [trees, setTrees] = useState<Trees>({})
  const index = indexes?.find((one) => one.folder === chosen)
  const root = index?.root ?? null
  const namespace = index?.namespace ?? null

  const seen = useRef(new Map<string, CodeIndexState>())
  useEffect(() => {
    const fresh = new Set<string>()
    for (const one of indexes ?? []) {
      if (one.root === null) continue
      const before = seen.current.get(one.root)
      if (before !== undefined && isNewIndex(before, one)) fresh.add(one.root)
      seen.current.set(one.root, one)
    }
    if (fresh.size === 0) return
    setTrees((now) => [...fresh].reduce((all, one) => changed(all, one, readAnew), now))
  }, [indexes])

  // The levels being read, so that none is asked for twice.
  const asked = useRef(new Set<string>())
  const tree = root === null || namespace === null ? null : (trees[root] ?? EMPTY)
  useEffect(() => {
    if (root === null || namespace === null || tree === null) return
    const { reading } = tree
    const read = (id: string, load: () => Promise<CodeNode[]>) => {
      const request = JSON.stringify([root, namespace, reading, id])
      if (tree.levels.get(id)?.reading === reading || asked.current.has(request)) return
      asked.current.add(request)
      const put = (level: Level) => {
        asked.current.delete(request)
        setTrees((now) =>
          changed(now, root, (before) =>
            // An answer about an index that has changed since is let go.
            before.reading === reading
              ? { ...before, levels: new Map(before.levels).set(id, level) }
              : before,
          ),
        )
      }
      load().then(
        (nodes) => put({ reading, nodes }),
        (error: unknown) =>
          put({ reading, error: error instanceof Error ? error.message : String(error) }),
      )
    }
    read(TOP, async () =>
      (await loadMap(transport, namespace)).areas.map((area) => ({ kind: 'area', ...area })),
    )
    for (const { id, node } of visibleRows(tree)) {
      if (node.kind !== 'file' && tree.open.has(id)) {
        read(id, () => loadChildren(transport, namespace, node))
      }
    }
  }, [root, namespace, tree])

  const onToggle = useCallback(
    (id: string) => {
      if (root === null) return
      setTrees((now) =>
        changed(now, root, (before) => {
          const open = new Set(before.open)
          if (!open.delete(id)) open.add(id)
          return { ...before, open, revealed: null }
        }),
      )
    },
    [root],
  )

  const reveal = useCallback(
    (of: string, above: readonly string[], node: AreaNode | ClusterNode) => {
      const id = nodeId(node)
      const ids = [...above.map((key) => `area:${key}`), id]
      setTrees((now) =>
        changed(now, of, (before) => ({
          ...before,
          open: new Set([...before.open, ...ids]),
          revealed: id,
        })),
      )
    },
    [],
  )

  const onRevealed = useCallback(() => {
    if (root !== null)
      setTrees((now) => changed(now, root, (tree) => ({ ...tree, revealed: null })))
  }, [root])

  const onRetry = useCallback(
    (id: string) => {
      if (root === null) return
      setTrees((now) =>
        changed(now, root, (before) => {
          const levels = new Map(before.levels)
          levels.delete(id)
          return { ...before, levels }
        }),
      )
    },
    [root],
  )

  const readAgain = useCallback(() => {
    if (root !== null) setTrees((now) => changed(now, root, readAnew))
  }, [root])

  return {
    view: tree === null ? null : { tree, onToggle, onRetry, onRevealed },
    readAgain,
    reveal,
  }
}
