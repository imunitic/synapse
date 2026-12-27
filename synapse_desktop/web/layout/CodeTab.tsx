// The Code tab of the Changes sidebar, for a terminal session: how the code index of each repository
// in the folder bar stands, where it is not up to date, with the button that brings it up to date, a
// search over all of them, and the areas of the repository chosen there.

import { useEffect, useId, useRef, useState } from 'react'
import type { CodeIndexState } from '../../shared/transport.ts'
import { ActionRow, AreaTree, GroupRow, type RowActions } from '../components/AreaTree.tsx'
import { repositoryName } from '../domain/changes.ts'
import {
  askText,
  FIND_LIMIT,
  SITES_LIMIT,
  type AreaNode,
  type ClusterNode,
  type CodeHits,
  type CodeSite,
} from '../domain/code-index.ts'
import { readDiskText } from '../domain/file-texts.ts'
import type { AreaTreeView } from '../state/useAreaTree.ts'
import type { CodeIndexesState } from '../state/useCodeIndexes.ts'
import {
  useCodeSearch,
  type CodeSearch,
  type SearchAnswer,
  type SearchedRepository,
  type SearchMode,
} from '../state/useCodeSearch.ts'
import { transport } from '../transport/index.ts'

// A file chosen in the tab, as it was on disk then, and the line it was chosen for.
export interface OpenedFile {
  repository: { name: string; folder: string }
  path: string
  text: string
  line: number | null
}

// What is said of an index that is not up to date, and the button beside it, when there is one.
function standing({ state, namespace, error }: CodeIndexState): { text: string; action?: string } {
  switch (state) {
    case 'none':
      return { text: 'Not in a git repository.' }
    case 'missing':
      return { text: 'No code index yet.', action: 'Build' }
    case 'running':
      return { text: namespace === null ? 'Building the index…' : 'Refreshing the index…' }
    case 'failed':
      return { text: error ?? 'The index could not be built.', action: 'Try again' }
    case 'behind':
      return error === null
        ? { text: 'The index is behind the checkout.', action: 'Refresh' }
        : {
            text: `The index is behind the checkout, and refreshing it failed: ${error}`,
            action: 'Try again',
          }
    case 'current':
      return { text: '' }
  }
}

function IndexLine({
  index,
  name,
  onRefresh,
}: {
  index: CodeIndexState
  name: string
  onRefresh: () => void
}) {
  const { text, action } = standing(index)
  return (
    <li className="code-index">
      <span className="code-index-text">
        <strong title={index.folder}>{name}</strong>{' '}
        <span className="muted" role={index.error === null ? 'status' : 'alert'}>
          {text}
        </span>
      </span>
      {action !== undefined && (
        <button
          className="secondary"
          aria-label={`${action}: the code index of ${name}`}
          onClick={onRefresh}
        >
          {action}
        </button>
      )}
    </li>
  )
}

const MODES: Record<SearchMode, { name: string; hint: string }> = {
  files: { name: 'Files', hint: 'Part of a path' },
  areas: { name: 'Areas', hint: 'A name, a folder or a word' },
  symbols: { name: 'Symbols', hint: 'A whole name, then Enter' },
  callers: { name: 'Callers', hint: 'A whole name, then Enter' },
}

function SearchForm({ search }: { search: CodeSearch }) {
  return (
    <form
      className="panel-search code-search"
      role="search"
      onSubmit={(event) => {
        event.preventDefault()
        search.onSubmit()
      }}
    >
      <input
        type="search"
        aria-label="Search the code"
        placeholder={MODES[search.mode].hint}
        spellCheck={false}
        maxLength={200}
        value={search.text}
        onChange={(event) => search.onText(event.target.value)}
      />
      <select
        aria-label="What to search for"
        value={search.mode}
        onChange={(event) => search.onMode(event.target.value as SearchMode)}
      >
        {Object.entries(MODES).map(([mode, { name }]) => (
          <option key={mode} value={mode}>
            {name}
          </option>
        ))}
      </select>
    </form>
  )
}

// The cluster of a file or a place; nothing for a file that no cluster holds.
function InCluster({ hit }: { hit: CodeHits['files'][number] | CodeSite }) {
  if (hit.cluster_name === '') return null
  return <span className="area-counts muted small">{hit.cluster_name}</span>
}

function AreaHit({ node, onOpen }: { node: AreaNode | ClusterNode; onOpen: () => void }) {
  const nameId = useId()
  return (
    <button className="area-row" aria-labelledby={nameId} onClick={onOpen}>
      <GroupRow node={node} open={null} nameId={nameId} />
    </button>
  )
}

// A file, or with `site` a place in one, that opens when it is chosen.
function FileHit({
  hit,
  site,
  place,
  onOpen,
}: {
  hit: CodeHits['files'][number] | CodeSite
  site?: CodeSite
  // The path, with the line when it is known.
  place: string
  onOpen: () => void
}) {
  const nameId = useId()
  return (
    <button className="area-row" aria-labelledby={nameId} onClick={onOpen}>
      {/* The whole line has the tooltip, since the button to ask the agent covers its end. */}
      <span
        className="area-line"
        title={hit.area_name === '' ? undefined : `In the area ${hit.area_name}`}
      >
        <span id={nameId} className="code-hit-path">
          {place}
        </span>
        <InCluster hit={hit} />
      </span>
      {site !== undefined && (
        <code className="code-hit-text muted small" title={site.text}>
          {site.text}
        </code>
      )}
    </button>
  )
}

function HitRows({
  answer,
  actions,
  onOpen,
}: {
  answer: Extract<SearchAnswer, { hits: unknown }>
  actions: RowActions
  onOpen: (node: AreaNode | ClusterNode) => void
}) {
  switch (answer.kind) {
    case 'files':
      return answer.hits.map((file) => {
        const id = `found:${file.path}`
        return (
          <li key={file.path}>
            <ActionRow
              id={id}
              name={file.path}
              target={{ kind: 'file', path: file.path }}
              actions={actions}
            >
              <FileHit
                hit={file}
                place={file.path}
                onOpen={() => actions.onOpenFile(id, file.path, null)}
              />
            </ActionRow>
          </li>
        )
      })
    case 'areas':
      return answer.hits.map((node) => (
        <li key={`${node.kind}:${node.key}`}>
          <ActionRow id={`found:${node.key}`} name={node.name} target={node} actions={actions}>
            <AreaHit node={node} onOpen={() => onOpen(node)} />
          </ActionRow>
        </li>
      ))
    case 'sites':
      // A line can hold two calls of one name, so a place is no key.
      return answer.hits.map((site, at) => {
        const { path, line } = site
        const place = line > 0 ? `${path}:${line}` : path
        const id = `found:${at}:${place}`
        return (
          <li key={at}>
            <ActionRow
              id={id}
              name={place}
              target={
                answer.defines === null
                  ? { kind: 'place', path, line }
                  : { kind: 'symbol', name: answer.defines, path, line }
              }
              actions={actions}
            >
              <FileHit
                hit={site}
                site={site}
                place={place}
                onOpen={() => actions.onOpenFile(id, path, line > 0 ? line : null)}
              />
            </ActionRow>
          </li>
        )
      })
  }
}

function Answer({
  answer,
  actions,
  onOpen,
}: {
  answer: SearchAnswer
  actions: RowActions
  onOpen: (node: AreaNode | ClusterNode) => void
}) {
  switch (answer.kind) {
    case 'searching':
      return (
        <p className="area-note muted" role="status">
          Searching…
        </p>
      )
    case 'failed':
      return (
        <p className="area-note" role="alert">
          {answer.error}
        </p>
      )
    case 'no-grammar':
      return (
        <p className="area-note muted">
          No grammar for this repository's languages. The synapse-grammar skill adds one.
        </p>
      )
  }
  if (answer.hits.length === 0) {
    return (
      <p className="area-note muted" role="status">
        Nothing found.
      </p>
    )
  }
  return (
    <>
      <ul className="code-hits">
        <HitRows answer={answer} actions={actions} onOpen={onOpen} />
      </ul>
      {answer.more && (
        <p className="area-note muted">
          {/* Typing more does not narrow the places of a whole name. */}
          {answer.kind === 'sites'
            ? `More than ${SITES_LIMIT}: only the first ${SITES_LIMIT} show.`
            : `More than ${FIND_LIMIT}: type more to narrow it.`}
        </p>
      )}
    </>
  )
}

// Reads the files that are chosen. Only the last one chosen is opened, and none once the tab is gone.
function useOpenFile(onOpened: (file: OpenedFile) => void) {
  const [refused, setRefused] = useState<{ root: string; row: string; why: string } | null>(null)
  const last = useRef(0)
  useEffect(
    () => () => {
      last.current += 1
    },
    [],
  )
  const open = (row: string, root: string, file: Omit<OpenedFile, 'text'>) => {
    const turn = (last.current += 1)
    setRefused(null)
    readDiskText(transport, root, file.path).then(
      (text) => {
        if (last.current === turn) onOpened({ ...file, text })
      },
      (error: unknown) => {
        if (last.current !== turn) return
        setRefused({ root, row, why: error instanceof Error ? error.message : String(error) })
      },
    )
  }
  return { refused, open }
}

// The Code tab: the areas of a repository's code index, and the indexes that need a refresh.
export function CodeTab({
  state,
  folders,
  works,
  chosen,
  tree,
  onReveal,
  onOpened,
  onAsk,
  onRefreshIndex,
}: {
  state: CodeIndexesState
  // The folders of the bar, which the repositories are named among; none while the session's folder
  // is not known.
  folders: readonly string[]
  // The folder the session's program works in, which need not be in the bar.
  works: string | null
  // The folder of the repository whose areas show.
  chosen: string | null
  // Its areas; null while it has no index that can be read.
  tree: AreaTreeView | null
  // An area or a cluster of a repository is to be opened in its tree, with the areas above it, whose
  // keys these are.
  onReveal: (
    repository: SearchedRepository,
    above: readonly string[],
    node: AreaNode | ClusterNode,
  ) => void
  // A file that was chosen has been read, and is to be shown.
  onOpened: (file: OpenedFile) => void
  // Puts a text into the agent's prompt; null where no agent runs in the session.
  onAsk: ((text: string) => void) | null
  onRefreshIndex: (folder: string) => void
}) {
  const search = useCodeSearch(state.indexes, onReveal)
  const files = useOpenFile(onOpened)
  if (folders.length === 0) return <p className="panel-empty">The folder is not known yet.</p>
  const { indexes, error } = state
  const stale = indexes?.filter((one) => one.state !== 'current') ?? []
  // Not known when the bar has not that folder: then every repository is named in full, which the
  // agent finds wherever it works.
  const ownRoot = indexes?.find((one) => one.folder === works)?.root
  const shown = indexes?.find((one) => one.folder === chosen)
  const actionsIn = ({ folder, root, namespace }: SearchedRepository): RowActions => ({
    onOpenFile: (row, path, line) =>
      files.open(row, root, {
        repository: { name: repositoryName(folder, folders), folder: root },
        path,
        line,
      }),
    refused: files.refused?.root === root ? files.refused : null,
    onAsk:
      onAsk === null
        ? null
        : (target) =>
            onAsk(
              askText(target, root === ownRoot ? { own: true } : { own: false, root, namespace }),
            ),
  })
  return (
    <>
      {error !== null && (
        <p className="panel-empty" role="alert">
          {error}
        </p>
      )}
      {indexes === null && error === null && <p className="panel-empty">Reading the code index…</p>}
      {indexes !== null && indexes.every((one) => one.state === 'none') ? (
        <p className="panel-empty">No folder here is in a git repository.</p>
      ) : (
        stale.length > 0 && (
          <ul className="code-indexes" aria-label="Code indexes">
            {stale.map((one) => (
              <IndexLine
                key={one.folder}
                index={one}
                name={repositoryName(one.folder, folders)}
                onRefresh={() => onRefreshIndex(one.folder)}
              />
            ))}
          </ul>
        )
      )}
      {indexes?.some((one) => one.namespace !== null) === true && (
        <div
          className="code-browse"
          onKeyDown={(event) => {
            if (event.key !== 'Escape' || event.nativeEvent.isComposing || search.text === '')
              return
            event.preventDefault()
            event.currentTarget.querySelector('input')?.focus()
            search.onClear()
          }}
        >
          <SearchForm search={search} />
          {search.groups !== null && (
            <div className="code-results" role="group" aria-label="Search results">
              {search.groups.map(({ repository, answer }) => {
                const name = repositoryName(repository.folder, folders)
                return (
                  <section key={repository.root} aria-label={name}>
                    {folders.length > 1 && (
                      <h3 className="code-results-name" title={repository.folder}>
                        {name}
                      </h3>
                    )}
                    <Answer
                      answer={answer}
                      actions={actionsIn(repository)}
                      onOpen={(node) => search.onOpen(repository, node)}
                    />
                  </section>
                )
              })}
            </div>
          )}
          {search.groups === null &&
            tree !== null &&
            shown !== undefined &&
            shown.root !== null &&
            shown.namespace !== null && (
              // Another repository starts with its own first row.
              <AreaTree
                key={shown.folder}
                label={`Areas of ${repositoryName(shown.folder, folders)}`}
                view={tree}
                actions={actionsIn({
                  folder: shown.folder,
                  root: shown.root,
                  namespace: shown.namespace,
                })}
              />
            )}
        </div>
      )}
    </>
  )
}
