// The changes of what is being looked at. A terminal session, and a run that goes on: what is not
// committed, one group for each repository it is shown in, the working folder and each folder shown
// next to it (see session-folders.ts), each against its last commit, asked for again now and then
// while the window is in use. A run that saved a patch when it ended: that patch, read once, with no
// repository asked, until the run is continued.

import { useCallback, useEffect, useRef, useState } from 'react'
import { changeSet, type ChangeSet } from '../domain/changes.ts'
import { readRunPatch, readSummary } from '../domain/executions.ts'
import { transport } from '../transport/index.ts'
import {
  followHead,
  followShownHead,
  onSessionFoldersChange,
  sessionFoldersOf,
  startSessionFolder,
  type SessionFolders,
} from './session-folders.ts'

// What is being looked at.
export type ChangesSource =
  { kind: 'session'; session: string } | { kind: 'run'; executionId: string; records?: string }

// The changes of one repository of what is looked at.
export interface ChangeGroup {
  // The folder, which tells the group from the others; the run's id for its saved changes.
  id: string
  folder: string
  set: ChangeSet
  // The commit's tree the changes are from, for reading a file's content: from it to the working
  // tree now.
  // Null for saved changes, which hold every file's content and have no repository behind them.
  origin: { folder: string; before: string } | null
}

export type ChangesState =
  // Nothing is being looked at: the page is not a terminal session or a run.
  | { status: 'none' }
  // The folder is not known yet.
  | { status: 'waiting' }
  | { status: 'loading' }
  // The folder is not in a git repository, so there is no diff to show.
  | { status: 'no-repository' }
  | { status: 'failed'; error: string }
  // `saved` is the id of the run whose saved patch the one group is; null for changes read from
  // repositories.
  | { status: 'ready'; groups: ChangeGroup[]; saved: string | null }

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

// Whose folders are read: the terminal session, or the run.
export function ownerOf(source: ChangesSource): string {
  return source.kind === 'session' ? source.session : source.executionId
}

function keyOf(source: ChangesSource | null): string | null {
  return source === null ? null : `${source.kind}:${ownerOf(source)}`
}

// One folder against its last commit, which is read each time since the agent may commit; null when
// the folder is not in a repository. The position HEAD is at is passed to follow.
async function folderGroup(
  folder: string,
  follow: (head: string | null) => void = () => undefined,
): Promise<ChangeGroup | null> {
  const last = (await transport.snapshotChanges(folder)).tree
  if (last === null) return null
  const answer = await transport.diffChanges(folder, last)
  if (!answer.repository) return null
  follow(answer.head)
  return {
    id: folder,
    folder,
    set: changeSet(answer.patch, answer.added),
    origin: { folder, before: last },
  }
}

// The folders of what is looked at; null while there are none. A run's start with the folder its
// record says it works in.
async function foldersOf(source: ChangesSource): Promise<SessionFolders | null> {
  const owner = ownerOf(source)
  const held = sessionFoldersOf(owner)
  if (held !== null || source.kind === 'session') return held
  const { directory } = await readSummary(transport, owner, source.records)
  if (directory === null) return null
  startSessionFolder(owner, directory)
  return sessionFoldersOf(owner)
}

async function readFolders(
  owner: string,
  { folder, shown }: SessionFolders,
  current: () => boolean,
): Promise<ChangesState> {
  // A branch switch changes the folders kept, which asks for the changes again.
  const own = await folderGroup(folder, (head) => {
    if (current()) followHead(owner, head)
  })
  if (own === null) return { status: 'no-repository' }
  const groups = [own]
  for (const other of shown ?? []) {
    const group = await folderGroup(other, (head) => {
      if (current()) followShownHead(owner, other, head)
    })
    if (group !== null) groups.push(group)
  }
  return { status: 'ready', groups, saved: null }
}

// The saved changes of a run, or null while it has saved none.
async function readSaved(run: string, records?: string): Promise<ReadyState | null> {
  try {
    const patch = await readRunPatch(transport, run, records)
    if (patch === null) return null
    const set = changeSet(patch, [])
    const group = { id: run, folder: '', set, origin: null }
    return { status: 'ready', groups: [group], saved: run }
  } catch (error) {
    if ((error as { code?: unknown }).code === 'too_large')
      throw new Error('The saved changes of this run are too large to show.', { cause: error })
    throw error
  }
}

// `liveCalls` goes up when a tool call of the run that can change files has finished, which is when
// the changes are asked for again while the sidebar is open. `going` is whether the run goes on: what
// it saved before it was continued is then not its changes.
export function useChanges(
  source: ChangesSource | null,
  open: boolean,
  liveCalls = 0,
  going = false,
): { state: ChangesState; refresh: () => void } {
  const [state, setState] = useState<ChangesState>({ status: 'none' })
  // Changes when the folders kept do, and asks for the changes again at once.
  const [tick, setTick] = useState(0)
  const asking = useRef(false)
  // Asked for while a read was going on: it is read again when that one is done, so that what was
  // written meanwhile is not missed.
  const queued = useRef(false)
  // What is being looked at, so that the answer for another is let go.
  const latest = useRef<ChangesSource | null>(null)
  const key = keyOf(source)
  // The saved changes last read, which do not change.
  const saved = useRef<ReadyState | null>(null)
  // Whether the run goes on, for a read, and what it was when the changes were last asked for.
  const isGoing = useRef(going)
  const askedGoing = useRef(going)

  useEffect(() => onSessionFoldersChange(() => setTick((n) => n + 1)), [])

  const ask = useCallback(async (what: ChangesSource | null, first: boolean) => {
    if (what === null) {
      setState({ status: 'none' })
      return
    }
    const wanted = keyOf(what)
    const current = () => keyOf(latest.current) === wanted
    if (isGoing.current) saved.current = null
    if (what.kind === 'run' && saved.current?.saved === what.executionId) {
      setState(saved.current)
      return
    }
    if (asking.current) {
      queued.current = true
      return
    }
    asking.current = true
    if (first) setState({ status: 'loading' })
    try {
      const ended =
        what.kind === 'run' && !isGoing.current
          ? await readSaved(what.executionId, what.records)
          : null
      let next: ChangesState
      if (ended !== null) {
        saved.current = ended
        next = ended
      } else {
        const folders = await foldersOf(what)
        next =
          folders === null
            ? { status: 'waiting' }
            : await readFolders(ownerOf(what), folders, current)
      }
      if (current()) setState(next)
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

  useEffect(() => {
    isGoing.current = going
  }, [going])

  // Another thing, or its folders changing, is looked at from the start.
  useEffect(() => {
    latest.current = source
    void ask(source, true)
    // The source is its key: a new object with the same key is the same thing.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, tick, ask])

  // A run that was continued, or has ended, has other changes than before.
  useEffect(() => {
    if (askedGoing.current === going) return
    askedGoing.current = going
    void ask(latest.current, false)
  }, [going, ask])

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
