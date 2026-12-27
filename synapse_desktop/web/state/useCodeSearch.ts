// The search of the Code tab: a text looked for in the code index of every repository in the folder
// bar at once. Each repository answers for itself, so that a slow or failing one holds up no other.

import { useCallback, useEffect, useRef, useState } from 'react'
import type { CodeIndexState } from '../../shared/transport.ts'
import {
  areasAbove,
  find,
  sites,
  type AreaNode,
  type ClusterNode,
  type CodeHits,
  type CodeSite,
} from '../domain/code-index.ts'
import { transport } from '../transport/index.ts'

// What the code search looks for.
export type SearchMode = 'files' | 'areas' | 'symbols' | 'callers'

// A repository that is searched: its folder in the bar, and where its index is.
export interface SearchedRepository {
  folder: string
  root: string
  namespace: string
}

// What one repository answers to a search.
export type SearchAnswer =
  | { kind: 'searching' }
  | { kind: 'failed'; error: string }
  | { kind: 'no-grammar' }
  // `more` is whether there are others beyond the most that are asked for.
  | { kind: 'files'; hits: CodeHits['files']; more: boolean }
  | { kind: 'areas'; hits: (AreaNode | ClusterNode)[]; more: boolean }
  // `defines` is the name that is defined at these places; null when they are calls.
  | { kind: 'sites'; hits: CodeSite[]; more: boolean; defines: string | null }

// The answer of one repository.
export interface SearchGroup {
  repository: SearchedRepository
  answer: SearchAnswer
}

// The code search and what can be done to it.
export interface CodeSearch {
  mode: SearchMode
  text: string
  // One for each repository, in the order of the bar; null while nothing is searched for.
  groups: SearchGroup[] | null
  onMode: (mode: SearchMode) => void
  onText: (text: string) => void
  // Searches now for what is typed.
  onSubmit: () => void
  onClear: () => void
  // Opens an area or a cluster that was found in the tree, which ends the search.
  onOpen: (repository: SearchedRepository, node: AreaNode | ClusterNode) => void
}

const TYPING_MS = 250
const LEAST_TYPED = 2

interface Asked {
  mode: SearchMode
  text: string
}

// Whether a mode searches while the person types. The others read the table of every name, so they
// wait for Enter.
function searchesTyping(mode: SearchMode): boolean {
  return mode === 'files' || mode === 'areas'
}

// What is searched for when `text` is in the box of a mode that searches while typing.
function typed(mode: SearchMode, text: string): Asked | null {
  return searchesTyping(mode) && text.length >= LEAST_TYPED ? { mode, text } : null
}

// The repositories that have an index, each once: two folders of the bar can be in the same one.
function searched(indexes: readonly CodeIndexState[]): SearchedRepository[] {
  const byRoot = new Map<string, SearchedRepository>()
  for (const { folder, root, namespace } of indexes) {
    if (root !== null && namespace !== null && !byRoot.has(root)) {
      byRoot.set(root, { folder, root, namespace })
    }
  }
  return [...byRoot.values()]
}

async function search({ mode, text }: Asked, namespace: string): Promise<SearchAnswer> {
  if (searchesTyping(mode)) {
    const { files, areas, clusters, more } = await find(transport, namespace, text)
    if (mode === 'files') return { kind: 'files', hits: files, more: more.files }
    return {
      kind: 'areas',
      hits: [
        ...areas.map((area): AreaNode => ({ kind: 'area', ...area })),
        ...clusters.map((cluster): ClusterNode => ({ kind: 'cluster', ...cluster })),
      ],
      more: more.areas || more.clusters,
    }
  }
  const symbols = mode === 'symbols'
  const found = await sites(transport, namespace, text, symbols ? 'defs' : 'calls')
  if (!found.symbols) return { kind: 'no-grammar' }
  return {
    kind: 'sites',
    hits: found.rows,
    more: found.more,
    defines: symbols ? found.name : null,
  }
}

function failed(error: unknown): SearchAnswer {
  return { kind: 'failed', error: error instanceof Error ? error.message : String(error) }
}

// `indexes` are the states of the repositories in the folder bar, null while they are not known.
// `onReveal` gets an area or a cluster to open in the tree, with the keys of the areas above it.
export function useCodeSearch(
  indexes: readonly CodeIndexState[] | null,
  onReveal: (
    repository: SearchedRepository,
    above: readonly string[],
    node: AreaNode | ClusterNode,
  ) => void,
): CodeSearch {
  const [mode, setMode] = useState<SearchMode>('files')
  const [text, setText] = useState('')
  const [asked, setAsked] = useState<Asked | null>(null)
  const wanted = text.trim()

  useEffect(() => {
    if (!searchesTyping(mode)) return
    const timer = setTimeout(() => {
      const next = typed(mode, wanted)
      // What Enter or a change of mode has asked for already is not asked for again.
      setAsked((now) =>
        now !== null && now.mode === next?.mode && now.text === next.text ? now : next,
      )
    }, TYPING_MS)
    return () => clearTimeout(timer)
  }, [mode, wanted])

  // As texts, since the list is a new one after each read of the states. A state or a stamp that
  // changed may mean an index that changed, which is searched again.
  const repositories = JSON.stringify(searched(indexes ?? []))
  const states = JSON.stringify(indexes?.map((one) => [one.state, one.stamp]) ?? [])

  // The answers so far, by the root of the repository, and the search they are for.
  const [found, setFound] = useState<{
    asked: Asked | null
    answers: Readonly<Record<string, SearchAnswer>>
  }>({ asked: null, answers: {} })
  const put = useCallback((asked: Asked, root: string, answer: SearchAnswer) => {
    setFound((now) => ({
      asked,
      answers: { ...(now.asked === asked ? now.answers : {}), [root]: answer },
    }))
  }, [])

  useEffect(() => {
    if (asked === null) return
    let dropped = false
    for (const { root, namespace } of JSON.parse(repositories) as SearchedRepository[]) {
      void search(asked, namespace)
        .catch(failed)
        .then((answer) => {
          if (!dropped) put(asked, root, answer)
        })
    }
    return () => {
      dropped = true
    }
  }, [asked, repositories, states, put])

  const latest = useRef(asked)
  latest.current = asked

  const clear = () => {
    setText('')
    setAsked(null)
  }

  return {
    mode,
    text,
    groups:
      asked === null
        ? null
        : (JSON.parse(repositories) as SearchedRepository[]).map((repository) => ({
            repository,
            answer: (found.asked === asked ? found.answers[repository.root] : undefined) ?? {
              kind: 'searching',
            },
          })),
    onMode: (next) => {
      setMode(next)
      setAsked(typed(next, wanted))
    },
    onText: (next) => {
      setText(next)
      if (next.trim() === '') setAsked(null)
    },
    onSubmit: () => {
      if (wanted !== '')
        setAsked(searchesTyping(mode) ? typed(mode, wanted) : { mode, text: wanted })
    },
    onClear: clear,
    onOpen: (repository, node) => {
      if (asked === null) return
      areasAbove(transport, repository.namespace, node).then(
        (above) => {
          // The person has gone on to something else.
          if (latest.current !== asked) return
          clear()
          onReveal(repository, above, node)
        },
        (error: unknown) => put(asked, repository.root, failed(error)),
      )
    },
  }
}
