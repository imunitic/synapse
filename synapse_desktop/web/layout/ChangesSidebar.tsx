// The sidebar of changes, on the right of the window.

import { useMemo, useRef, useState } from 'react'
import type { CodeIndexState } from '../../shared/transport.ts'
import { RefreshButton } from '../components/RefreshButton.tsx'
import {
  FileChanges,
  OpenedView,
  type Chosen,
  type OpenedTexts,
  type Shut,
} from '../components/FileChanges.tsx'
import { imageFiles, type ImageFiles } from '../domain/change-image.ts'
import type { Branch } from '../../shared/changes.ts'
import { baseName, groupTotals, pathMatches, repositoryName } from '../domain/changes.ts'
import type { TextFiles } from '../domain/file-texts.ts'
import { parseUnifiedDiff } from '../domain/unified-diff.ts'
import type { ChangesTab } from '../state/state.ts'
import type { CommitListState, CommitViewState } from '../state/useCommits.ts'
import type { ChangeGroup } from '../state/folder-groups.ts'
import type { ChangesState } from '../state/useChanges.ts'
import { useAreaTree } from '../state/useAreaTree.ts'
import type { CodeIndexesState } from '../state/useCodeIndexes.ts'
import { CodeView } from '../components/CodeView.tsx'
import { terminalInput } from '../state/terminal-input.ts'
import { CodeTab, type OpenedFile } from './CodeTab.tsx'
import { GitTab } from './GitTab.tsx'
import { ActivityTab } from './ActivityTab.tsx'
import { RunActivityTab } from './RunActivityTab.tsx'
import type { ActionKind } from '../domain/activity.ts'
import { FolderBar, type FolderBarProps } from './FolderBar.tsx'
import { pasteToAgent, ReviewBar, useHarness, useReview } from './ReviewBar.tsx'
import type { DiffReview } from '../components/FileChanges.tsx'
import {
  composeComment,
  isOfRepository,
  nameComments,
  type ReviewComment,
} from '../domain/review.ts'
import { addComment } from '../state/reviews.ts'
import type { FileDiff } from '../domain/unified-diff.ts'
import { transport } from '../transport/index.ts'
import { useResizableWidth } from './use-resizable-width.ts'
import { useWithin } from '../state/use-within.ts'
import { ResizeHandle } from './ResizeHandle.tsx'

const TAB_NAMES: Record<ChangesTab, string> = {
  changes: 'Changes',
  git: 'Git',
  code: 'Code',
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

// What the sidebar has of what a terminal session's conversation did: its Activity tab.
export interface SessionActivity {
  session: string
  kinds: readonly ActionKind[]
  onKinds: (kinds: ActionKind[]) => void
  file: string | null
  onFile: (file: string | null) => void
}

// What the sidebar has of a run's step activity: its Activity tab, and showing a file an activity
// named among the run's changes.
export interface RunActivity {
  executionId: string
  records?: string
  onShowChange: (path: string) => void
  // A child run named in the activity is to be opened on its page.
  onOpenRun: (executionId: string) => void
  // The waiting session of a run without a terminal is to be opened in one.
  onOpenInTerminal: (executionId: string, title: string) => void
}

// The tab the sidebar shows and choosing another, for what has more than the changes to show.
export interface SidebarTabs {
  tab: ChangesTab
  onTab: (tab: ChangesTab) => void
}

// The commits of the chosen repository, the folder shown or one added to it: the Git tab.
export interface SessionGit {
  list: CommitListState
  view: CommitViewState
  commit: string | null
  readFile: ((path: string) => Promise<FileDiff | null>) | null
  imageFiles: ImageFiles | null
  onCommit: (commit: string | null) => void
  // What the commits are searched for, empty for no search, and whose commits they are.
  query: string
  searchKey: string
  onSearch: (query: string) => void
  onLoadMore: () => void
  onRefresh: () => Promise<void>
  loadBranches: () => Promise<Branch[]>
}

// The code indexes of the repositories in the folder bar: the Code tab.
export interface SessionCode {
  state: CodeIndexesState
  // The folder the session's program works in; null while it is not known.
  works: string | null
  onReadAgain: () => Promise<CodeIndexState[] | null>
  onRefreshIndex: (folder: string) => Promise<void>
}

// How a file of a group that is new is read: its patch from the group's commit to the working tree
// now.
function fileReader(
  origin: NonNullable<ChangeGroup['origin']>,
): (path: string) => Promise<FileDiff | null> {
  return (path) =>
    transport
      .diffChanges(origin.folder, origin.before, path)
      .then((answer) => parseUnifiedDiff(answer.patch)[0] ?? null)
}

// The versions of a group's changed images: the old ones in the group's commit, the new ones in the
// working tree.
function groupImages(origin: NonNullable<ChangeGroup['origin']>): ImageFiles {
  return imageFiles(transport, origin.folder, { before: origin.before })
}

// Where the whole versions of a group's changed files are read; none for a run's saved changes,
// which have no repository behind them.
function groupTexts(group: ChangeGroup, name: string): TextFiles | null {
  if (group.origin === null) return null
  return { repository: name, folder: group.folder, read: groupImages(group.origin).read }
}

// One repository's changes when several are shown: a heading with its name and its totals, which
// opens and shuts the list below it.
function RepositoryGroup({
  group,
  name,
  focusFile,
  shut,
  chosen,
  review,
  images,
  onOpenTexts,
}: {
  group: ChangeGroup
  name: string
  focusFile: string | null
  shut: Shut
  chosen: Chosen
  review: DiffReview | null
  // Whether changed images show as pictures.
  images: boolean
  onOpenTexts: (opened: OpenedTexts) => void
}) {
  const open = !shut.items.includes(group.id)
  const readFile = useMemo(
    () => (group.origin === null ? null : fileReader(group.origin)),
    [group.origin],
  )
  const pictures = useMemo(
    () => (!images || group.origin === null ? null : groupImages(group.origin)),
    [images, group.origin],
  )
  const totals = groupTotals(group.set)
  return (
    <section className="changes-repository" aria-label={name}>
      <button
        className="changes-folder"
        aria-expanded={open}
        title={group.folder}
        onClick={() => shut.onToggle(group.id)}
      >
        <span aria-hidden="true">{open ? '▾' : '▸'}</span> <strong>{name}</strong>{' '}
        <span className="muted small">
          {totals.files} {totals.files === 1 ? 'file' : 'files'}
        </span>{' '}
        <span className="changes-added">+{totals.added}</span>{' '}
        <span className="changes-removed">−{totals.removed}</span>
      </button>
      {open && totals.files > 0 && (
        <FileChanges
          set={group.set}
          focusFile={focusFile}
          resetKey={`${group.id}|${focusFile ?? ''}`}
          readFile={readFile}
          shut={shut}
          chosen={chosen}
          scope={group.id}
          review={review}
          imageFiles={pictures}
          texts={groupTexts(group, name)}
          onOpenTexts={onOpenTexts}
        />
      )}
    </section>
  )
}

// The changes of what is being looked at, one group for each repository: a list of the files, and
// the diff of the one chosen. A file that is new is a row that is opened to be read. The Git tab has
// the commits of the chosen repository, the session's folder or one added to it. A terminal session
// also has the Code and Activity tabs, and its diffs can be commented on. Each of these is there only when its
// prop is given.
export function ChangesSidebar({
  state,
  onRefresh,
  focusFile,
  tabs,
  git,
  code,
  comments: reviewSession,
  folders,
  activity,
  runActivity,
  shut,
  chosen: chosenFiles,
}: {
  state: ChangesState
  onRefresh: () => Promise<void>
  // The file an activity asked for, by the whole path it names it with.
  focusFile: string | null
  // The tabs and the one shown; none when there is only the changes to show.
  tabs: SidebarTabs | null
  // The Git tab's commits; none when nothing with a folder is looked at, or the run's changes are
  // saved.
  git: SessionGit | null
  // The Code tab of a terminal session; none on a run's page.
  code: SessionCode | null
  // The terminal session whose diffs can be commented on and sent to its agent; none for a run.
  comments: string | null
  // The folder bar: the folder the changes are of and the repositories added to it.
  folders: FolderBarProps | null
  // The Activity tab of a terminal session: the kinds of action it shows, and showing a file the
  // conversation changed; none on a run's page.
  activity: SessionActivity | null
  // The Activity tab of a run; none on a terminal session's.
  runActivity: RunActivity | null
  // The repositories and folders shut in the lists of the session or the run shown.
  shut: Shut
  // The file chosen in each list of the session or the run shown.
  chosen: Chosen
}) {
  const { width, handleProps } = useResizableWidth({ ...CHANGES_WIDTH, edge: 'right' })
  const sidebar = useRef<HTMLElement>(null)
  const within = useWithin(sidebar)

  const groups: ChangeGroup[] = state.status === 'ready' ? state.groups : []
  const single = groups.length === 1 ? groups[0] : undefined
  const saved = state.status === 'ready' && state.saved !== null
  const files = groups.flatMap((g) => g.set.files)
  const singleOrigin = single?.origin
  const readFile = useMemo(
    () => (singleOrigin == null ? null : fileReader(singleOrigin)),
    [singleOrigin],
  )
  // Changed images show as pictures in a terminal session only.
  const images = reviewSession !== null
  const pictures = useMemo(
    () => (!images || singleOrigin == null ? null : groupImages(singleOrigin)),
    [images, singleOrigin],
  )

  const hasActivity = activity !== null || runActivity !== null
  // A tab that this page has not is the changes: a run's saved changes have no Git tab.
  const chosen = tabs === null ? 'changes' : tabs.tab
  const tab =
    (chosen === 'git' && git === null) ||
    (chosen === 'code' && code === null) ||
    (chosen === 'activity' && !hasActivity)
      ? 'changes'
      : chosen
  const onGit = git !== null && tab === 'git'
  const onCode = code !== null && tab === 'code'
  const onActivity = hasActivity && tab === 'activity'
  const codeFolder = onCode ? (folders?.chosen ?? null) : null
  const areas = useAreaTree(code?.state.indexes ?? null, codeFolder)
  const again: { label: string; read: () => Promise<void>; busy?: boolean } = onGit
    ? { label: 'Read the commits again', read: git.onRefresh }
    : onCode
      ? {
          label: 'Refresh the code index',
          // The index of the repository chosen is built again only when it is not current.
          read: async () => {
            areas.readAgain()
            const indexes = await code.onReadAgain()
            const state = indexes?.find((one) => one.folder === codeFolder)?.state
            if (codeFolder !== null && (state === 'behind' || state === 'missing'))
              await code.onRefreshIndex(codeFolder)
          },
          busy: code.state.indexes?.find((one) => one.folder === codeFolder)?.state === 'running',
        }
      : { label: 'Read the changes again', read: onRefresh }
  const comments = useReview(reviewSession)
  const { harness, present } = useHarness(reviewSession)
  // What the review bar says was last done, of the session it was done in.
  const [said, setSaid] = useState<{ session: string; text: string } | null>(null)
  // The file of a comment chosen in the review bar, shown in the tab it was written in.
  const [shown, setShown] = useState<{ path: string; commit: string | null } | null>(null)
  // The file open over the window. It stays until it is closed, whatever the lists show by then.
  const [opened, setOpened] = useState<OpenedTexts | null>(null)
  // The same for a file chosen in the Code tab.
  const [openedFile, setOpenedFile] = useState<OpenedFile | null>(null)
  // The folders the repositories are named among.
  const shownFolders = folders === null ? [] : [folders.folder, ...folders.added]
  // Each repository's diff marks only the lines of its own comments, and a new comment keeps the
  // folder given.
  const reviewFor = (
    commit: string | null,
    mine: (comment: ReviewComment) => boolean,
    folder: string | undefined,
  ): DiffReview | null =>
    reviewSession === null
      ? null
      : {
          commit,
          comments: comments.filter(mine),
          onComment: (comment) =>
            addComment(reviewSession, folder === undefined ? comment : { ...comment, folder }),
          onSend:
            harness && present ? (comment) => sendNow(reviewSession, { ...comment, folder }) : null,
        }
  // Sends one comment on its own; the comments of the review stay where they are.
  const sendNow = (session: string, comment: Omit<ReviewComment, 'id'>): string | null => {
    const text = nameComments([{ ...comment, id: '' }], shownFolders)
      .map(composeComment)
      .join('')
    const { sent, said } = pasteToAgent(session, text)
    if (!sent) return said
    setSaid(said === null ? null : { session, text: said })
    return null
  }
  const changesReview = (folder: string) => reviewFor(null, (c) => c.folder === folder, folder)
  // A comment on a commit keeps a folder only when the repository is an added one.
  const commitReview = (commit: string | null) =>
    folders === null
      ? null
      : reviewFor(
          commit,
          (c) => isOfRepository(c, folders.chosen, folders.folder),
          folders.chosen === folders.folder ? undefined : folders.chosen,
        )
  const showComment = (comment: ReviewComment) => {
    if (comment.commit !== null && folders !== null) {
      const folder = comment.folder ?? folders.folder
      // A commit cannot be shown once its repository is not.
      if (!shownFolders.includes(folder)) return
      folders.onChoose(folder)
    }
    setShown({ path: comment.path, commit: comment.commit })
    if (tabs === null || git === null) return
    tabs.onTab(comment.commit === null ? 'changes' : 'git')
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
    <aside ref={sidebar} className="changes" aria-label="Changes" style={{ width }}>
      <ResizeHandle
        className="changes-resize"
        label="Resize the Changes sidebar"
        handleProps={handleProps}
      />
      <div className="panel-header">
        {tabs === null ? (
          <h2 className="panel-title">Changes</h2>
        ) : (
          <div className="changes-tabs" role="tablist" aria-label="What the sidebar shows">
            {(['changes', 'git', 'code', 'activity'] as const)
              .filter(
                (name) =>
                  (name !== 'git' || git !== null) &&
                  (name !== 'code' || code !== null) &&
                  (name !== 'activity' || hasActivity),
              )
              .map((name) => (
                <button
                  key={name}
                  className="changes-tab"
                  role="tab"
                  aria-selected={tab === name}
                  onClick={() => tabs.onTab(name)}
                >
                  {TAB_NAMES[name]}
                </button>
              ))}
          </div>
        )}
        {/* The activity follows as it goes: there is nothing to read again. */}
        {!onActivity && !saved && (
          // Each tab has a button of its own, so that one does not turn for the reading of another.
          <RefreshButton
            key={again.label}
            label={again.label}
            onRefresh={again.read}
            busy={again.busy}
          />
        )}
      </div>
      {folders !== null && !onActivity && (
        <FolderBar {...folders} selecting={onGit ? 'commits' : onCode ? 'code' : null} />
      )}
      {onActivity && runActivity !== null && (
        <RunActivityTab
          executionId={runActivity.executionId}
          records={runActivity.records}
          onShowChange={runActivity.onShowChange}
          onOpenRun={runActivity.onOpenRun}
          onOpenInTerminal={runActivity.onOpenInTerminal}
        />
      )}
      {onActivity && activity !== null && (
        <ActivityTab
          within={within}
          session={activity.session}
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
          imageFiles={images ? git.imageFiles : null}
          texts={
            git.imageFiles === null || folders === null
              ? null
              : {
                  repository: repositoryName(folders.chosen, shownFolders),
                  folder: folders.chosen,
                  read: git.imageFiles.read,
                }
          }
          onOpenTexts={setOpened}
          onCommit={git.onCommit}
          query={git.query}
          searchKey={git.searchKey}
          onSearch={git.onSearch}
          onLoadMore={git.onLoadMore}
          loadBranches={git.loadBranches}
          review={commitReview(git.commit)}
          shut={shut}
          chosen={chosenFiles}
          focusFile={shown !== null && shown.commit === git.commit ? shown.path : null}
        />
      )}
      {onCode && (
        // Another session starts with an empty search.
        <CodeTab
          key={reviewSession}
          state={code.state}
          folders={shownFolders}
          works={code.works}
          chosen={folders?.chosen ?? null}
          tree={areas.view}
          onReveal={({ folder, root }, above, node) => {
            folders?.onChoose(folder)
            areas.reveal(root, above, node)
          }}
          onOpened={setOpenedFile}
          onAsk={
            harness && reviewSession !== null
              ? (text) => terminalInput(reviewSession)?.insert(text)
              : null
          }
          onRefreshIndex={(folder) => void code.onRefreshIndex(folder)}
        />
      )}
      {!onGit && !onCode && !onActivity && (
        <>
          {state.status === 'waiting' && (
            <p className="panel-empty">The folder is not known yet.</p>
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
          {state.status === 'ready' && state.outside !== null && (
            <p className="panel-empty">{state.outside} is not in a git repository.</p>
          )}
          {saved && files.length > 0 && (
            <p className="panel-empty" role="status">
              What this run changed, as saved when it ended.
            </p>
          )}
          {state.status === 'ready' && missing !== null && (
            <p className="panel-empty" role="status">
              {saved
                ? `${missing} is not among the changes the run saved.`
                : `${missing} has no changes that are not committed. If it was committed, its commit is in the Git tab.`}
            </p>
          )}
          {state.status === 'ready' && files.length === 0 && (
            <p className="panel-empty">
              {saved ? 'This run changed nothing.' : 'Everything is committed.'}
            </p>
          )}
          {state.status === 'ready' && files.length > 0 && single !== undefined && (
            <FileChanges
              set={single.set}
              focusFile={changesFocus}
              resetKey={`${single.id}|${changesFocus ?? ''}`}
              readFile={readFile}
              shut={shut}
              chosen={chosenFiles}
              scope={single.id}
              review={changesReview(single.folder)}
              imageFiles={pictures}
              texts={groupTexts(single, repositoryName(single.folder, shownFolders))}
              onOpenTexts={setOpened}
            />
          )}
          {/* Several repositories scroll together, so the ones below the first can be reached. */}
          {state.status === 'ready' && files.length > 0 && groups.length > 1 && (
            <div className="changes-repositories">
              {groups.map((g) => (
                <RepositoryGroup
                  key={g.id}
                  group={g}
                  name={repositoryName(g.folder, shownFolders)}
                  focusFile={changesFocus}
                  shut={shut}
                  chosen={chosenFiles}
                  review={changesReview(g.folder)}
                  images={images}
                  onOpenTexts={setOpened}
                />
              ))}
            </div>
          )}
        </>
      )}
      {reviewSession !== null && (
        <ReviewBar
          session={reviewSession}
          comments={nameComments(comments, shownFolders)}
          said={said?.session === reviewSession ? said.text : null}
          onSaid={(text) => setSaid(text === null ? null : { session: reviewSession, text })}
          onShow={showComment}
        />
      )}
      {opened !== null && <OpenedView opened={opened} onClose={() => setOpened(null)} />}
      {openedFile !== null && <CodeView {...openedFile} onClose={() => setOpenedFile(null)} />}
    </aside>
  )
}
