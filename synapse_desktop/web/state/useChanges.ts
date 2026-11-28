// What the thing being looked at has changed, one group for each repository it is shown in. A
// terminal session: what is not committed in its working folder and in each folder shown next to it
// (see session-folders.ts). A run: the folder it works in, or the folder its view was moved to in
// place of that one, and each repository added to it, each from its start snapshot to its end
// snapshot, or to the working tree while the run goes on (see run-repositories.ts). Asked for again
// now and then while the window is in use. Each answer of a session says where HEAD is.

import { useCallback, useEffect, useRef, useState } from 'react'
import { baseName, changeSet, type ChangeSet } from '../domain/changes.ts'
import { readRunChanges } from '../domain/run-changes.ts'
import { transport } from '../transport/index.ts'
import {
  endRunRepositories,
  onRunRepositoriesChange,
  runFolderOf,
  runFoldersShown,
} from './run-repositories.ts'
import {
  followHead,
  onSessionFoldersChange,
  sessionFoldersOf,
  type SessionFolders,
} from './session-folders.ts'

// What is being looked at.
export type ChangesSource =
  { kind: 'session'; session: string } | { kind: 'run'; executionId: string }

// The changes of one repository of what is looked at.
export interface ChangeGroup {
  // The folder, which names the group.
  id: string
  // The folder's own name, for its heading.
  name: string
  folder: string
  set: ChangeSet
  // What the changes are between, for reading a file's content: two snapshots, or a snapshot and
  // the working tree now when after is null.
  origin: { folder: string; before: string; after: string | null }
}

export type ChangesState =
  // Nothing is being looked at: the page is not a terminal session or a run.
  | { status: 'none' }
  // The session's folder is not known yet.
  | { status: 'waiting' }
  | { status: 'loading' }
  // The folder is not in a git repository, so there is no diff to show.
  | { status: 'no-repository' }
  | { status: 'failed'; error: string }
  | {
      status: 'ready'
      kind: 'session' | 'run'
      groups: ChangeGroup[]
      // A run that has ended is shown against the working tree now, because it has no end snapshot.
      live: boolean
      // A snapshot the run pinned is no longer in its repository.
      gone: boolean
      // A run's view was moved to a folder, which is shown in place of the run's own.
      moved: boolean
    }

type ReadyState = Extract<ChangesState, { status: 'ready' }>

// How many files the changes hold, for the icon.
export function fileCount(state: ChangesState): number | null {
  return state.status === 'ready'
    ? state.groups.reduce((sum, group) => sum + group.set.files.length, 0)
    : null
}

// How often the changes are asked for again while the sidebar shows them, and while it is shut and
// only its count is wanted.
const OPEN_MS = 4000
const SHUT_MS = 15000

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Whether a host said a snapshot is not in the repository.
function isNotFound(error: unknown): boolean {
  return (
    typeof error === 'object' &&
    error !== null &&
    (error as { code?: unknown }).code === 'not_found'
  )
}

function keyOf(source: ChangesSource | null): string | null {
  if (source === null) return null
  return source.kind === 'session' ? `session:${source.session}` : `run:${source.executionId}`
}

function groupOf(
  folder: string,
  set: ChangeSet,
  before: string,
  after: string | null,
): ChangeGroup {
  return { id: folder, name: baseName(folder), folder, set, origin: { folder, before, after } }
}

// One folder of a session against its last commit, which is read each time since the agent may
// commit; null when the folder is not in a repository. The position HEAD is at is passed to follow.
async function sessionGroup(
  folder: string,
  follow: (head: string | null) => void = () => undefined,
): Promise<ChangeGroup | null> {
  const last = (await transport.snapshotChanges(folder, 'head')).tree
  if (last === null) return null
  const answer = await transport.diffChanges(folder, last)
  if (!answer.repository) return null
  follow(answer.head)
  return groupOf(folder, changeSet(answer.patch, answer.added), last, null)
}

async function readSession(
  session: string,
  { folder, shown }: SessionFolders,
  current: () => boolean,
): Promise<ChangesState> {
  // A branch switch changes the session's folders, which asks for the changes again.
  const own = await sessionGroup(folder, (head) => {
    if (current()) followHead(session, head)
  })
  if (own === null) return { status: 'no-repository' }
  const groups = [own]
  for (const other of shown ?? []) {
    const group = await sessionGroup(other)
    if (group !== null) groups.push(group)
  }
  return { status: 'ready', kind: 'session', groups, live: false, gone: false, moved: false }
}

async function readRun(executionId: string): Promise<ReadyState> {
  const run = await readRunChanges(transport, executionId)
  const running = run.status === 'running'
  // An ended run pins the end of each folder kept for it, once.
  if (!running) await endRunRepositories(transport, executionId)
  const shown = runFoldersShown(executionId, { directory: run.directory, ...run.snapshots })
  const moved = runFolderOf(executionId) !== null
  const groups: ChangeGroup[] = []
  let live = false
  let gone = false
  for (const { folder, start, end } of shown) {
    // A run that ended without an end snapshot is shown against the working tree now.
    const after = running ? null : end
    try {
      const answer =
        after === null
          ? await transport.diffChanges(folder, start)
          : await transport.diffChanges(folder, start, undefined, after)
      if (!answer.repository) continue
      if (!running && after === null) live = true
      groups.push(groupOf(folder, changeSet(answer.patch, answer.added), start, after))
    } catch (error) {
      if (!isNotFound(error)) throw error
      gone = true
    }
  }
  return { status: 'ready', kind: 'run', groups, live, gone, moved }
}

// `liveCalls` goes up when a tool call of the run that can change files has finished, which is when
// the changes are asked for again while the sidebar is open.
export function useChanges(
  source: ChangesSource | null,
  open: boolean,
  liveCalls = 0,
): { state: ChangesState; refresh: () => void } {
  const [state, setState] = useState<ChangesState>({ status: 'none' })
  // Changes when a session's folders do, and asks for the changes again at once.
  const [tick, setTick] = useState(0)
  const asking = useRef(false)
  // Asked for while a read was going on: it is read again when that one is done, so that what was
  // written meanwhile is not missed.
  const queued = useRef(false)
  // What is being looked at, so that the answer for another is let go.
  const latest = useRef<ChangesSource | null>(null)
  const key = keyOf(source)

  useEffect(() => onSessionFoldersChange(() => setTick((n) => n + 1)), [])

  const ask = useCallback(async (what: ChangesSource | null, first: boolean) => {
    if (what === null) {
      setState({ status: 'none' })
      return
    }
    const wanted = keyOf(what)
    const current = () => keyOf(latest.current) === wanted
    let folders: SessionFolders | null = null
    if (what.kind === 'session') {
      folders = sessionFoldersOf(what.session)
      if (folders === null) {
        setState({ status: 'waiting' })
        return
      }
    }
    if (asking.current) {
      queued.current = true
      return
    }
    asking.current = true
    if (first) setState({ status: 'loading' })
    try {
      const next =
        what.kind === 'run'
          ? await readRun(what.executionId)
          : folders !== null
            ? await readSession(what.session, folders, current)
            : null
      if (next !== null && current()) setState(next)
    } catch (error) {
      if (current()) setState({ status: 'failed', error: messageOf(error) })
    } finally {
      asking.current = false
      if (queued.current) {
        queued.current = false
        void ask(latest.current, false)
      }
    }
  }, [])

  // A change of a run's folders, or an end pinned in one, is read again; quietly, as the clock does.
  useEffect(() => onRunRepositoriesChange(() => void ask(latest.current, false)), [ask])

  // Another thing, or a session's folders changing, is looked at from the start.
  useEffect(() => {
    latest.current = source
    void ask(source, true)
    // The source is its key: a new object with the same key is the same thing.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, tick, ask])

  // Opening the sidebar reads them again at once, not at the next turn of the clock, and so does
  // each tool call of the run that can have changed files while it is open.
  useEffect(() => {
    if (open) void ask(latest.current, false)
  }, [open, key, liveCalls, ask])

  // Then again now and then, when the window is in use, and when it is come back to.
  useEffect(() => {
    if (key === null) return
    const again = () => {
      if (document.visibilityState === 'visible') void ask(latest.current, false)
    }
    const timer = setInterval(again, open ? OPEN_MS : SHUT_MS)
    window.addEventListener('focus', again)
    return () => {
      clearInterval(timer)
      window.removeEventListener('focus', again)
    }
  }, [key, open, ask])

  const refresh = useCallback(() => {
    void ask(latest.current, false)
  }, [ask])

  return { state, refresh }
}
