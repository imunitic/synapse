import { useMemo, useState } from 'react'
import { RefreshIcon } from '../components/icons.tsx'
import { FileChanges, type Shut } from '../components/FileChanges.tsx'
import {
  baseName,
  groupTotals,
  leftOutLabel,
  pathMatches,
  shortHash,
  sinceLabel,
  type ChangesBase,
} from '../domain/changes.ts'
import { timeAgo } from '../domain/format.ts'
import { parseUnifiedDiff } from '../domain/unified-diff.ts'
import type { ChangesTab } from '../state/state.ts'
import type { CommitListState, CommitViewState } from '../state/useCommits.ts'
import type { ChangeGroup } from '../state/change-groups.ts'
import type { ChangesState } from '../state/useChanges.ts'
import { GitTab } from './GitTab.tsx'
import { ActivityTab } from './ActivityTab.tsx'
import type { ActionKind } from '../domain/activity.ts'
import { FolderBar, type FolderBarProps } from './FolderBar.tsx'
import { ReviewBar, useReview } from './ReviewBar.tsx'
import type { DiffReview } from '../components/FileChanges.tsx'
import type { ReviewComment } from '../domain/review.ts'
import { addComment } from '../state/reviews.ts'
import type { FileDiff } from '../domain/unified-diff.ts'
import { transport } from '../transport/index.ts'
import { useResizableWidth } from './use-resizable-width.ts'
import { ResizeHandle } from './ResizeHandle.tsx'

const TAB_NAMES: Record<ChangesTab, string> = {
  changes: 'Changes',
  git: 'Git',
  activity: 'Activity',
}

// The width the Changes sidebar starts at and may be dragged to, kept under `key`; the Outline
// sidebar shares it.
export const CHANGES_WIDTH = {
  key: 'synapse-desktop.changes-width',
  min: 300,
  max: 900,
  initial: 460,
}

// What the sidebar has of a terminal session's commits: the Git tab, which only a session has.
export interface SessionActivity {
  kinds: readonly ActionKind[]
  onKinds: (kinds: ActionKind[]) => void
  file: string | null
  onFile: (file: string | null) => void
}

export interface SessionGit {
  tab: ChangesTab
  onTab: (tab: ChangesTab) => void
  list: CommitListState
  view: CommitViewState
  commit: string | null
  readFile: ((path: string) => Promise<FileDiff | null>) | null
  onCommit: (commit: string | null) => void
  onLoadMore: () => void
  onRefresh: () => void
}

// How a file of a group that is new is read: its patch between the group's two snapshots, or from
// its snapshot to the working tree now.
function fileReader(origin: ChangeGroup['origin']): (path: string) => Promise<FileDiff | null> {
  return (path) =>
    (origin.after === null
      ? transport.diffChanges(origin.folder, origin.before, path)
      : transport.diffChanges(origin.folder, origin.before, path, origin.after)
    ).then((answer) => parseUnifiedDiff(answer.patch)[0] ?? null)
}

// What a repository's changes leave out: a line saying how many commits came in and from where,
// which shows and hides them. Nothing when none is left out.
function LeftOut({ group: { from, count, commits } }: { group: ChangeGroup }) {
  const [open, setOpen] = useState(false)
  if (from === null || count === 0) return null
  const now = new Date()
  // The list holds the newest commits only, when there are many.
  const more = count - commits.length
  return (
    <div className="changes-left-out">
      <button
        className="changes-left-out-line muted small"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
      >
        <span aria-hidden="true">{open ? '▾' : '▸'}</span> {leftOutLabel(count, from)}
      </button>
      {open && (
        <ul className="changes-left-out-commits" aria-label="Commits left out">
          {commits.map((commit) => (
            <li key={commit.hash} title={commit.hash}>
              <div>
                <span className="mono muted">{shortHash(commit.hash)}</span> {commit.subject}
              </div>
              <div className="muted small">
                {commit.author} · {timeAgo(commit.time, now)}
              </div>
            </li>
          ))}
          {more > 0 && <li className="muted small">and {more} more</li>}
        </ul>
      )}
    </div>
  )
}

// One repository's changes when several are shown: a heading with its folder's name and its totals,
// which opens and shuts the list below it.
function RepositoryGroup({
  group,
  focusFile,
  shut,
  review,
}: {
  group: ChangeGroup
  focusFile: string | null
  shut: Shut
  review: DiffReview | null
}) {
  const open = !shut.items.includes(group.origin.folder)
  const readFile = useMemo(() => fileReader(group.origin), [group.origin])
  const totals = groupTotals(group.set)
  return (
    <section className="changes-repository" aria-label={group.name}>
      <button
        className="changes-folder"
        aria-expanded={open}
        title={group.folder}
        onClick={() => shut.onToggle(group.origin.folder)}
      >
        <span aria-hidden="true">{open ? '▾' : '▸'}</span> <strong>{group.name}</strong>{' '}
        <span className="muted small">
          {totals.files} {totals.files === 1 ? 'file' : 'files'}
        </span>{' '}
        <span className="changes-added">+{totals.added}</span>{' '}
        <span className="changes-removed">−{totals.removed}</span>
      </button>
      {open && <LeftOut group={group} />}
      {open && totals.files > 0 && (
        <FileChanges
          set={group.set}
          focusFile={focusFile}
          resetKey={`${group.id}|${focusFile ?? ''}`}
          readFile={readFile}
          shut={shut}
          scope={group.origin.folder}
          review={review}
        />
      )}
    </section>
  )
}

// The changes of what is being looked at, one group for each repository: a list of the files, and
// the diff of the one chosen. A file that is new is a row that is opened to be read. A terminal
// session also has a Git tab with the commits of its branch.
export function ChangesSidebar({
  state,
  onRefresh,
  live,
  focusFile,
  onBase,
  git,
  comments: reviewSession,
  folders,
  activity,
  shut,
}: {
  state: ChangesState
  onRefresh: () => void
  // A step of the run is running: its changes are asked for after each tool call, and on Refresh.
  live: boolean
  // The file an activity asked for, by the whole path it names it with.
  focusFile: string | null
  // What a session's changes are to be against was chosen.
  onBase: (base: ChangesBase) => void
  // The Git tab of a terminal session; none on a run's page, which has its changes only.
  git: SessionGit | null
  // The terminal session whose diffs can be commented on and sent to its agent; none for a run.
  comments: string | null
  // The folder bar: the folder the changes are of and the repositories added to it.
  folders: FolderBarProps | null
  // The Activity tab of a terminal session: the kinds of action it shows, and showing a file the
  // conversation changed; none on a run's page.
  activity: SessionActivity | null
  // The repositories and folders shut in the lists of the session or the run shown.
  shut: Shut
}) {
  const { width, handleProps } = useResizableWidth({ ...CHANGES_WIDTH, edge: 'right' })

  const groups: ChangeGroup[] = state.status === 'ready' ? state.groups : []
  const single = groups.length === 1 ? groups[0] : undefined
  const files = groups.flatMap((g) => g.set.files)
  // Several repositories have their headings when there is something to say under one: a file, or
  // commits left out.
  const listed = files.length > 0 || groups.some((g) => g.count > 0)
  const singleOrigin = single?.origin
  const readFile = useMemo(
    () => (singleOrigin === undefined ? null : fileReader(singleOrigin)),
    [singleOrigin],
  )

  const onGit = git !== null && git.tab === 'git'
  const onActivity = git !== null && git.tab === 'activity' && activity !== null
  const comments = useReview(reviewSession)
  // The file of a comment chosen in the review bar, shown in the tab it was written in.
  const [shown, setShown] = useState<{ path: string; commit: string | null } | null>(null)
  // With several repositories shown, a comment in the Changes tab names its repository, and each
  // group marks only the lines of its own comments.
  const reviewFor = (commit: string | null, repository: string | null = null): DiffReview | null =>
    reviewSession === null
      ? null
      : {
          commit,
          comments: comments.filter((c) => (c.repository ?? null) === repository),
          onComment: (comment) =>
            addComment(reviewSession, repository === null ? comment : { ...comment, repository }),
        }
  const showComment = (comment: ReviewComment) => {
    setShown({ path: comment.path, commit: comment.commit })
    if (git === null) return
    git.onTab(comment.commit === null ? 'changes' : 'git')
    if (comment.commit !== null) git.onCommit(comment.commit)
  }
  const changesFocus = focusFile ?? (shown?.commit === null ? shown.path : null)
  // A file asked for that is not among the changes shown, by its name: the comparison chosen may not
  // have it, such as a file that is committed when only what is not committed is shown.
  const missing =
    changesFocus !== null && !files.some((f) => pathMatches(changesFocus, f.path))
      ? baseName(changesFocus)
      : null

  return (
    <aside className="changes" aria-label="Changes" style={{ width }}>
      <ResizeHandle
        className="changes-resize"
        label="Resize the Changes sidebar"
        handleProps={handleProps}
      />
      <div className="panel-header">
        {git === null ? (
          <h2 className="panel-title">Changes</h2>
        ) : (
          <div className="changes-tabs" role="tablist" aria-label="What the sidebar shows">
            {(['changes', 'git', 'activity'] as const).map((tab) => (
              <button
                key={tab}
                className="changes-tab"
                role="tab"
                aria-selected={git.tab === tab}
                onClick={() => git.onTab(tab)}
              >
                {TAB_NAMES[tab]}
              </button>
            ))}
          </div>
        )}
        {/* The activity follows as it goes: there is nothing to read again. */}
        {!onActivity && (
          <button
            className="icon-button"
            aria-label={onGit ? 'Read the commits again' : 'Read the changes again'}
            title={onGit ? 'Read the commits again' : 'Read the changes again'}
            onClick={onGit ? git.onRefresh : onRefresh}
          >
            <RefreshIcon />
          </button>
        )}
      </div>
      {folders !== null && !onActivity && <FolderBar {...folders} />}
      {onActivity && reviewSession !== null && (
        <ActivityTab
          session={reviewSession}
          kinds={activity.kinds}
          onKinds={activity.onKinds}
          file={activity.file}
          onFile={activity.onFile}
        />
      )}
      {onGit && (
        <GitTab
          list={git.list}
          view={git.view}
          commit={git.commit}
          readFile={git.readFile}
          onCommit={git.onCommit}
          onLoadMore={git.onLoadMore}
          review={reviewFor(git.commit)}
          shut={shut}
          focusFile={shown !== null && shown.commit === git.commit ? shown.path : null}
        />
      )}
      {!onGit && !onActivity && (
        <>
          {state.status === 'none' && (
            <p className="panel-empty">
              Changes are shown for a terminal session or a run: open one to see what an agent
              changed in its folder.
            </p>
          )}
          {state.status === 'waiting' && (
            <p className="panel-empty">The starting point of this session is not taken yet.</p>
          )}
          {state.status === 'loading' && <p className="panel-empty">Reading the changes…</p>}
          {state.status === 'no-repository' && (
            <p className="panel-empty">
              This folder is not in a git repository, so there is no diff to show.
            </p>
          )}
          {state.status === 'failed' && (
            <p className="panel-empty" role="alert">
              {state.error}
            </p>
          )}
          {state.status === 'ready' && state.kind === 'session' && (
            <div className="changes-steps" role="group" aria-label="Compared with">
              <button
                className="changes-step"
                aria-pressed={state.base === 'commit'}
                onClick={() => onBase('commit')}
              >
                Not committed
              </button>
              <button
                className="changes-step"
                aria-pressed={state.base === 'start'}
                onClick={() => onBase('start')}
              >
                {sinceLabel(state.position)}
              </button>
            </div>
          )}
          {state.status === 'ready' && state.kind === 'session' && missing !== null && (
            <p className="panel-empty" role="status">
              {missing} has no changes{' '}
              {state.base === 'commit'
                ? 'that are not committed. If it was committed, its commit is in the Git tab.'
                : `${sinceLabel(state.position).toLowerCase()}.`}
            </p>
          )}
          {state.status === 'ready' && state.gone && (
            <p className="panel-empty" role="status">
              The snapshots of this run are gone.
            </p>
          )}
          {state.status === 'ready' && state.kind === 'run' && state.live && (
            <p className="panel-empty" role="status">
              Shown live: this run has no end snapshot.
            </p>
          )}
          {state.status === 'ready' && files.length === 0 && !state.gone && (
            <p className="panel-empty">
              {state.kind === 'run'
                ? state.moved
                  ? 'Nothing has changed in the folders shown.'
                  : 'This run has changed nothing.'
                : state.base === 'commit'
                  ? 'Everything is committed.'
                  : state.position === null
                    ? 'Nothing has changed since this session started.'
                    : `Nothing has changed ${sinceLabel(state.position).toLowerCase()}.`}
            </p>
          )}
          {state.status === 'ready' && live && state.kind === 'run' && (
            <div className="changes-steps">
              <button className="changes-step" onClick={onRefresh}>
                Refresh
              </button>
            </div>
          )}
          {state.status === 'ready' && single !== undefined && (
            <LeftOut key={single.id} group={single} />
          )}
          {state.status === 'ready' && files.length > 0 && single !== undefined && (
            <FileChanges
              set={single.set}
              focusFile={changesFocus}
              resetKey={`${single.id}|${changesFocus ?? ''}`}
              readFile={readFile}
              shut={shut}
              scope={single.origin.folder}
              review={reviewFor(null)}
            />
          )}
          {state.status === 'ready' &&
            listed &&
            groups.length > 1 &&
            groups.map((g) => (
              <RepositoryGroup
                key={g.id}
                group={g}
                focusFile={changesFocus}
                shut={shut}
                review={reviewFor(null, g.name)}
              />
            ))}
        </>
      )}
      {reviewSession !== null && (
        <ReviewBar session={reviewSession} comments={comments} onShow={showComment} />
      )}
    </aside>
  )
}
