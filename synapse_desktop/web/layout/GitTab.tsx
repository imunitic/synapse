// The Git tab of the Changes sidebar: the commits of the branch checked out in the chosen
// repository, the folder of a terminal session or of a run or one added to it, newest first, a
// search of them, and what one of them changed. Read-only: committing, pushing and pulling are left
// to the agent.

import { useState } from 'react'
import type { Branch, Commit } from '../../shared/changes.ts'
import {
  Counts,
  FileChanges,
  type DiffReview,
  type OpenedTexts,
  type Chosen,
  type Shut,
} from '../components/FileChanges.tsx'
import type { ImageFiles } from '../domain/change-image.ts'
import type { TextFiles } from '../domain/file-texts.ts'
import { timeAgo } from '../domain/format.ts'
import type { FileDiff } from '../domain/unified-diff.ts'
import type { CommitListState, CommitViewState } from '../state/useCommits.ts'

// A commit by the first seven digits of its hash, as git shows it.
function short(hash: string): string {
  return hash.slice(0, 7)
}

function CommitRow({
  commit,
  named = false,
  now,
  onOpen,
}: {
  commit: Commit
  // Whether it is the commit a search names.
  named?: boolean
  now: Date
  onOpen: () => void
}) {
  return (
    <button
      className={named ? 'git-commit git-commit-named' : 'git-commit'}
      onClick={onOpen}
      title={commit.hash}
    >
      <span className="git-commit-text">
        <span className="git-commit-subject">
          <span className="mono muted">{short(commit.hash)}</span> {commit.subject}
        </span>
        <span className="git-commit-meta muted small">
          {named && <strong className="git-named">Named commit · </strong>}
          {commit.author} · {timeAgo(commit.time, now)}
        </span>
      </span>
      <Counts added={commit.added} removed={commit.removed} />
    </button>
  )
}

// The box above the commit list. Enter searches for what is typed, and emptying the box ends the
// search at once. The host takes at most 200 characters. While the box is in use the local branches
// are offered below it, those whose name holds what is typed; choosing one searches for its name,
// which lists its commits.
function CommitSearch({
  query,
  onSearch,
  loadBranches,
}: {
  query: string
  onSearch: (query: string) => void
  loadBranches: () => Promise<Branch[]>
}) {
  const [draft, setDraft] = useState(query)
  // A search ended or changed elsewhere is what the box then says.
  const [seen, setSeen] = useState(query)
  if (seen !== query) {
    setSeen(query)
    setDraft(query)
  }
  const [open, setOpen] = useState(false)
  const [branches, setBranches] = useState<Branch[]>([])
  const offer = () => {
    setOpen(true)
    // Without the branches the box still searches.
    loadBranches().then(setBranches, () => setBranches([]))
  }
  // What the box already searches for does not narrow the choice of another.
  const typed = draft === query ? '' : draft.trim().toLowerCase()
  const offered = open ? branches.filter((b) => b.name.toLowerCase().includes(typed)) : []
  const search = (text: string) => {
    setOpen(false)
    onSearch(text)
  }
  const now = new Date()

  return (
    <form
      className="panel-search"
      role="search"
      onSubmit={(event) => {
        event.preventDefault()
        search(draft.trim())
      }}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false)
      }}
      onKeyDown={(event) => {
        if (event.key !== 'Escape' || !open) return
        event.preventDefault()
        setOpen(false)
      }}
    >
      <input
        type="search"
        aria-label="Search the commits"
        placeholder="Hash, branch, message, author or path"
        maxLength={200}
        value={draft}
        onFocus={offer}
        onClick={() => {
          if (!open) offer()
        }}
        onChange={(event) => {
          setOpen(true)
          setDraft(event.target.value)
          if (event.target.value.trim() === '') onSearch('')
        }}
      />
      {offered.length > 0 && (
        <ul className="git-branches" aria-label="Branches">
          {offered.map((b) => (
            <li key={b.name}>
              <button
                type="button"
                className="git-branch"
                // The box keeps the focus, so that the list is there for the click.
                onMouseDown={(event) => event.preventDefault()}
                onClick={() => {
                  setDraft(b.name)
                  search(b.name)
                }}
              >
                <span className="git-branch-name">{b.name}</span>
                <span className="muted small">
                  {b.current ? 'checked out · ' : ''}
                  {timeAgo(b.time, now)}
                </span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </form>
  )
}

// The Git tab: the commits of a repository with their search, or one commit's changes.
export function GitTab({
  list,
  view,
  commit,
  readFile,
  imageFiles,
  texts,
  onOpenTexts,
  onCommit,
  query,
  searchKey,
  onSearch,
  onLoadMore,
  loadBranches,
  review,
  focusFile,
  shut,
  chosen,
}: {
  list: CommitListState
  view: CommitViewState
  // The commit shown, by its hash; none shows the list.
  commit: string | null
  readFile: ((path: string) => Promise<FileDiff | null>) | null
  // The versions of a changed image of the shown commit; none where it does not show as pictures.
  imageFiles: ImageFiles | null
  // Where the whole versions of a changed file of the shown commit are read; none while no commit is.
  texts: TextFiles | null
  onOpenTexts: (opened: OpenedTexts) => void
  onCommit: (commit: string | null) => void
  // What the commits are searched for; empty is no search.
  query: string
  // Whose commits are searched: another starts the box anew.
  searchKey: string
  onSearch: (query: string) => void
  onLoadMore: () => void
  loadBranches: () => Promise<Branch[]>
  // How the shown commit's diff is commented on, for a session's review; null for a run.
  review: DiffReview | null
  // A file of the shown commit to show, as a comment in the review asked.
  focusFile: string | null
  shut: Shut
  chosen: Chosen
}) {
  const now = new Date()

  if (commit !== null) {
    // The heading says what the list said of it, or its hash when the list does not have it.
    const listed =
      list.status === 'ready'
        ? [...(list.named === undefined ? [] : [list.named]), ...list.commits].find(
            (c) => c.hash === commit,
          )
        : undefined
    return (
      <>
        <div className="git-heading">
          <button className="link small" onClick={() => onCommit(null)}>
            ← Commits
          </button>
          <h3 className="git-title">
            <span className="mono">{short(commit)}</span>
            {listed !== undefined && (
              <>
                {' · '}
                {listed.subject}
                <span className="muted"> · {timeAgo(listed.time, now)}</span>
              </>
            )}
          </h3>
        </div>
        {view.status === 'loading' && <p className="panel-empty">Reading the commit…</p>}
        {view.status === 'failed' && (
          <p className="panel-empty" role="alert">
            {view.error}
          </p>
        )}
        {view.status === 'ready' && view.set.files.length === 0 && (
          <p className="panel-empty">This commit changed no files.</p>
        )}
        {view.status === 'ready' && view.set.files.length > 0 && (
          <FileChanges
            set={view.set}
            focusFile={focusFile}
            resetKey={`${view.hash}|${focusFile ?? ''}`}
            readFile={readFile}
            imageFiles={imageFiles}
            texts={texts}
            onOpenTexts={onOpenTexts}
            shut={shut}
            chosen={chosen}
            scope={view.hash}
            review={review}
          />
        )}
      </>
    )
  }

  const openNamed = () => {
    if (list.status === 'ready' && list.named !== undefined) onCommit(list.named.hash)
  }
  const searchable =
    list.status === 'loading' || list.status === 'ready' || list.status === 'failed'

  return (
    <>
      {searchable && (
        <CommitSearch
          key={searchKey}
          query={query}
          onSearch={onSearch}
          loadBranches={loadBranches}
        />
      )}
      {list.status === 'waiting' && <p className="panel-empty">The folder is not known yet.</p>}
      {list.status === 'loading' && (
        <p className="panel-empty">
          {query === '' ? 'Reading the commits…' : 'Searching the commits…'}
        </p>
      )}
      {list.status === 'no-repository' && (
        <p className="panel-empty">
          This folder is not in a git repository, so there are no commits to show.
        </p>
      )}
      {list.status === 'failed' && (
        <p className="panel-empty" role="alert">
          {list.error}
        </p>
      )}
      {list.status === 'ready' && list.commits.length === 0 && list.named === undefined && (
        <p className="panel-empty" role="status">
          {list.query === '' ? 'No commits yet.' : 'No commit matches.'}
        </p>
      )}
      {list.status === 'ready' && (list.commits.length > 0 || list.named !== undefined) && (
        <div className="git-commits" role="group" aria-label="Commits">
          {list.named !== undefined && (
            <CommitRow commit={list.named} named now={now} onOpen={openNamed} />
          )}
          {list.commits.map((c) => (
            <CommitRow key={c.hash} commit={c} now={now} onOpen={() => onCommit(c.hash)} />
          ))}
          {list.more && (
            <button
              className="secondary small git-more"
              disabled={list.loadingMore}
              onClick={onLoadMore}
            >
              {list.loadingMore ? 'Loading…' : 'Load more'}
            </button>
          )}
        </div>
      )}
    </>
  )
}
