// The commits the Git tab of the Changes sidebar shows for a terminal session or a run: those of the
// branch checked out in the repository chosen among the folders its changes are taken from, or those
// a search of them matches, and what one commit changed. Read when the tab is shown, when the window
// comes back into use, and when the search or the folders kept change, which choosing a repository
// and a branch switch in the session's folder do; not polled. Read-only.

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { Branch, Commit } from '../../shared/changes.ts'
import { imageFiles as filesOfImages, type ImageFiles } from '../domain/change-image.ts'
import { changeSet, type ChangeSet } from '../domain/changes.ts'
import { parseUnifiedDiff, type FileDiff } from '../domain/unified-diff.ts'
import { transport } from '../transport/index.ts'
import { chosenRepository, onSessionFoldersChange, sessionFoldersOf } from './session-folders.ts'

// The list of commits of the Git tab.
export type CommitListState =
  // Nothing with a folder, or the sidebar or the tab is not shown.
  | { status: 'none' }
  // The folder is not known yet.
  | { status: 'waiting' }
  | { status: 'loading' }
  | { status: 'no-repository' }
  | { status: 'failed'; error: string }
  // `query` is what the commits were searched for, empty for the list; `named` is the commit it
  // names, which is not among them.
  | {
      status: 'ready'
      query: string
      named?: Commit
      commits: Commit[]
      more: boolean
      loadingMore: boolean
    }

// The commit that is shown.
export type CommitViewState =
  | { status: 'none' }
  | { status: 'loading' }
  | { status: 'failed'; error: string }
  | { status: 'ready'; hash: string; set: ChangeSet }

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Reads the commits of a session's folder and the one that is shown.
export function useCommits(
  session: string | null,
  shown: boolean,
  commit: string | null,
  query: string,
): {
  list: CommitListState
  view: CommitViewState
  // The folder the commits are of, for reading a new file of one.
  readFile: ((path: string) => Promise<FileDiff | null>) | null
  // The versions of a changed image of the commit shown; none while no commit is.
  imageFiles: ImageFiles | null
  refresh: () => Promise<void>
  loadMore: () => void
  // The local branches of the repository the commits are of.
  loadBranches: () => Promise<Branch[]>
} {
  const [list, setList] = useState<CommitListState>({ status: 'none' })
  const [view, setView] = useState<CommitViewState>({ status: 'none' })
  // Changes when the folders kept do, which is when the repository or its branch may have.
  const [tick, setTick] = useState(0)
  useEffect(() => onSessionFoldersChange(() => setTick((n) => n + 1)), [])
  const kept = session === null ? null : sessionFoldersOf(session)
  const folder = kept === null ? null : chosenRepository(kept)
  // What is looked at, a new object each time it changes, so that an answer for what was looked at
  // before is let go, even when the same is looked at again.
  const looked = useMemo(() => ({ session, folder, query }), [session, folder, query])
  const latest = useRef(looked)
  latest.current = looked

  const readList = useCallback(
    async (first: boolean) => {
      if (session === null || !shown) {
        setList({ status: 'none' })
        return
      }
      if (folder === null) {
        setList({ status: 'waiting' })
        return
      }
      const asked = looked
      if (first) setList({ status: 'loading' })
      try {
        const answer = await transport.listCommits(folder, undefined, query || undefined)
        if (latest.current !== asked) return
        setList(
          answer.repository
            ? {
                status: 'ready',
                query,
                ...(answer.named === undefined ? {} : { named: answer.named }),
                commits: answer.commits,
                more: answer.more,
                loadingMore: false,
              }
            : { status: 'no-repository' },
        )
      } catch (error) {
        if (latest.current === asked) setList({ status: 'failed', error: messageOf(error) })
      }
    },
    [session, shown, folder, query, looked],
  )

  // Another session or search, the folders changing, or the tab being shown, reads the list from the
  // start.
  useEffect(() => {
    void readList(true)
  }, [readList, tick])

  // The window coming back into use reads it again, keeping what is shown meanwhile.
  useEffect(() => {
    if (!shown) return
    const again = () => {
      if (document.visibilityState === 'visible') void readList(false)
    }
    window.addEventListener('focus', again)
    document.addEventListener('visibilitychange', again)
    return () => {
      window.removeEventListener('focus', again)
      document.removeEventListener('visibilitychange', again)
    }
  }, [shown, readList])

  const loadMore = useCallback(() => {
    if (list.status !== 'ready' || !list.more || list.loadingMore || folder === null) return
    const last = list.commits[list.commits.length - 1]
    if (last === undefined) return
    const asked = looked
    setList({ ...list, loadingMore: true })
    transport
      .listCommits(folder, last.hash, query || undefined)
      .then((answer) => {
        if (latest.current !== asked) return
        setList((before) =>
          before.status === 'ready'
            ? {
                ...before,
                commits: [...before.commits, ...answer.commits],
                more: answer.more,
                loadingMore: false,
              }
            : before,
        )
      })
      .catch((error: unknown) => {
        if (latest.current === asked) setList({ status: 'failed', error: messageOf(error) })
      })
  }, [list, folder, query, looked])

  // The commit that is shown, read when it is chosen.
  useEffect(() => {
    if (!shown || commit === null || folder === null) {
      setView({ status: 'none' })
      return
    }
    let live = true
    setView({ status: 'loading' })
    transport
      .commitChanges(folder, commit)
      .then((answer) => {
        if (live)
          setView({ status: 'ready', hash: commit, set: changeSet(answer.patch, answer.added) })
      })
      .catch((error: unknown) => {
        if (live) setView({ status: 'failed', error: messageOf(error) })
      })
    return () => {
      live = false
    }
  }, [shown, commit, folder, tick])

  const readFile = useMemo(
    () =>
      folder === null || commit === null
        ? null
        : (path: string) =>
            transport
              .commitChanges(folder, commit, path)
              .then((answer) => parseUnifiedDiff(answer.patch)[0] ?? null),
    [folder, commit],
  )

  // Both versions come from the commit, whatever the files on disk hold: the new one as it has it,
  // the old one as its first parent has it. Named by the commit whose files are on screen.
  const viewed = view.status === 'ready' ? view.hash : null
  const imageFiles = useMemo(
    () =>
      folder === null || viewed === null
        ? null
        : filesOfImages(transport, folder, { commit: viewed }),
    [folder, viewed],
  )

  const refresh = useCallback(() => {
    // A commit does not change, but a page that could not read it tries again.
    if (commit !== null && folder !== null) setTick((n) => n + 1)
    return readList(false)
  }, [readList, commit, folder])

  const loadBranches = useCallback(
    () =>
      folder === null
        ? Promise.resolve([])
        : transport.listBranches(folder).then((answer) => answer.branches),
    [folder],
  )

  return { list, view, readFile, imageFiles, refresh, loadMore, loadBranches }
}
