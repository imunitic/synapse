// The folder each terminal session and each run's page shows, which its changes and commits are read
// from, with the folders it has been in and those shown next to it, by the id of the session or the
// run. A run's is the one it works in until another is typed. Kept for the life of the tab, so that a
// page that is loaded again still has them.

import type { Transport } from '../../shared/transport.ts'

// The folder whose changes a session or run shows.
export interface SessionFolders {
  // The folder shown: the one the session or the run works in, unless another was typed.
  folder: string
  // The folder the session's program works in, when the one shown is another that was typed.
  works?: string
  // Where HEAD is in the folder shown: a branch, or a commit when HEAD is detached; null until the changes are
  // read, and outside a git repository.
  head: string | null
  // The conversation of a harness in the session that the folder was taken from, when it was: a
  // shell that started in one folder has a harness started in another.
  source?: string
  // The harness whose conversation `source` is.
  harness?: 'Claude' | 'Codex' | 'Opencode'
  // The other folders the session has been in or has shown, in the order it came to them.
  known?: string[]
  // The other folders shown next to the current one, in the order they were added.
  shown?: string[]
  // The added folder the Git tab shows; none for the session's folder.
  git?: string
  // Where HEAD is in each added folder, by the folder, once its changes have been read.
  heads?: Record<string, string>
}

const KEY = 'synapse-desktop.session-folders'

function readAll(): Record<string, SessionFolders> {
  try {
    const raw = sessionStorage.getItem(KEY)
    const parsed: unknown = raw === null ? {} : JSON.parse(raw)
    return typeof parsed === 'object' && parsed !== null
      ? (parsed as Record<string, SessionFolders>)
      : {}
  } catch {
    return {}
  }
}

// Kept for the session of the browser; storage may be missing or full, and then it is kept here.
const kept = new Map<string, SessionFolders>()
const listeners = new Set<() => void>()
const moveListeners = new Set<(session: string) => void>()

// The folders kept for a session.
export function sessionFoldersOf(session: string): SessionFolders | null {
  return kept.get(session) ?? readAll()[session] ?? null
}

// Keeps a session's folders for as long as the browser tab lives; null drops them.
export function keepSessionFolders(session: string, folders: SessionFolders | null): void {
  const before = sessionFoldersOf(session)
  if (folders === null) kept.delete(session)
  else kept.set(session, folders)
  try {
    const all = readAll()
    if (folders === null) delete all[session]
    else all[session] = folders
    sessionStorage.setItem(KEY, JSON.stringify(all))
  } catch {
    // Not kept beyond this page.
  }
  for (const listener of listeners) listener()
  if (before === null || folders === null) return
  if (chosenRepository(before) === chosenRepository(folders)) return
  for (const listener of moveListeners) listener(session)
}

// Told when a session's folders are kept or dropped; the way to stop is what this returns.
export function onSessionFoldersChange(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

// Told the session or run whose Git tab goes to another repository, whatever put it there; the way
// to stop is what this returns.
export function onRepositoryChange(listener: (session: string) => void): () => void {
  moveListeners.add(listener)
  return () => moveListeners.delete(listener)
}

// Takes the folder a session or a run works in, unless it has one.
export function startSessionFolder(session: string, folder: string): void {
  if (sessionFoldersOf(session) === null) keepSessionFolders(session, { folder, head: null })
}

// Moves a session to the folder a harness started in it works in, when its conversation appears:
// that is where the changes to look at will be, whatever folder the session began in. Once for each
// conversation, so a page that is loaded again, and is told of it again, keeps what it has.
export function followHarnessFolder(
  session: string,
  folder: string,
  source: string,
  harness: 'Claude' | 'Codex' | 'Opencode',
): void {
  if (sessionFoldersOf(session)?.source === source) return
  keepSessionFolders(session, { folder, head: null, source, harness })
}

// Follows where HEAD is now in the session's current folder, as a diff answer says. A position of
// null changes nothing.
export function followHead(session: string, head: string | null): void {
  const now = sessionFoldersOf(session)
  if (now === null || head === null || now.head === head) return
  keepSessionFolders(session, { ...now, head })
}

// Follows where HEAD is now in a folder shown next to the session's current one, as a diff answer
// says. A position of null, or a folder no longer shown, changes nothing.
export function followShownHead(session: string, folder: string, head: string | null): void {
  const now = sessionFoldersOf(session)
  if (now?.shown?.includes(folder) !== true || head === null || now.heads?.[folder] === head) return
  keepSessionFolders(session, { ...now, heads: { ...now.heads, [folder]: head } })
}

// The folders with the HEAD positions of only the folders still shown.
function withShownHeads(folders: SessionFolders): SessionFolders {
  if (folders.heads === undefined) return folders
  const { heads, ...rest } = folders
  const kept = Object.entries(heads).filter(([one]) => folders.shown?.includes(one) === true)
  return kept.length === 0 ? rest : { ...rest, heads: Object.fromEntries(kept) }
}

// The sessions whose folders are being changed, so that one is changed at a time.
const changing = new Set<string>()

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Changes a session's folders with a folder a person typed, once the host says it is in a git
// repository. check says why the folder cannot be taken, and change gives the folders with it. plain
// says whether a folder outside a repository is taken too. Null when it is done, and otherwise why it
// is not.
async function takeTyped(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  typed: string,
  check: (start: SessionFolders, folder: string) => string | null | 'done',
  change: (now: SessionFolders, folder: string, head: string | null) => SessionFolders,
  plain: (now: SessionFolders, folder: string) => boolean = () => false,
): Promise<string | null> {
  const folder = typed.trim()
  if (folder === '') return 'Type the path of a folder.'
  const start = sessionFoldersOf(session)
  if (start === null) return 'The folder is not known yet.'
  const refused = check(start, folder)
  if (refused === 'done') return null
  if (refused !== null) return refused
  if (changing.has(session)) return 'The folder is being changed.'
  changing.add(session)
  try {
    const { tree, head } = await transport.snapshotChanges(folder)
    // Let go when the folder was changed meanwhile.
    const now = sessionFoldersOf(session)
    if (now?.folder !== start.folder) return 'The folder was changed meanwhile.'
    if (tree === null && !plain(now, folder)) return 'That folder is not in a git repository.'
    // A folder may have been removed meanwhile.
    const since = check(now, folder)
    if (since !== null) return since === 'done' ? null : since
    keepSessionFolders(session, change(now, folder, head))
    return null
  } catch (error) {
    return messageOf(error)
  } finally {
    changing.delete(session)
  }
}

// The folder the session's program works in, whatever folder is shown.
export function worksIn(folders: SessionFolders): string {
  return folders.works ?? folders.folder
}

// Moves a session to the folder a person typed. The folder it leaves stays known. Its program goes
// on where it is, and that folder is taken also when it is not in a git repository.
export async function followFolder(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  typed: string,
): Promise<string | null> {
  return takeTyped(
    transport,
    session,
    typed,
    (start, folder) => (start.folder === folder ? 'done' : null),
    (now, folder, head) => {
      const known = (now.known ?? []).filter((one) => one !== folder && one !== now.folder)
      const shown = (now.shown ?? []).filter((one) => one !== folder)
      return withShownHeads({
        folder,
        ...(worksIn(now) === folder ? {} : { works: worksIn(now) }),
        head,
        ...(now.source === undefined ? {} : { source: now.source }),
        ...(now.harness === undefined ? {} : { harness: now.harness }),
        known: [...known, now.folder],
        ...(shown.length === 0 ? {} : { shown }),
        // The folder moved to is no longer an added one.
        ...(now.git === undefined || now.git === folder ? {} : { git: now.git }),
        ...(now.heads === undefined ? {} : { heads: now.heads }),
      })
    },
    (now, folder) => worksIn(now) === folder,
  )
}

// The folders with one more that has been in them or has been shown.
function knowing(folders: SessionFolders, folder: string): string[] {
  const known = folders.known ?? []
  return known.includes(folder) ? known : [...known, folder]
}

// Why a folder cannot be added to those shown, if it cannot.
function shownAlready(folders: SessionFolders, folder: string): string | null {
  if (folders.folder === folder) return 'That is the folder shown already.'
  return folders.shown?.includes(folder) === true ? 'That folder is shown already.' : null
}

// Shows another folder next to the session's current one.
export async function showFolder(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  typed: string,
): Promise<string | null> {
  return takeTyped(transport, session, typed, shownAlready, (now, folder) => ({
    ...now,
    known: knowing(now, folder),
    shown: [...(now.shown ?? []), folder],
  }))
}

// Changes an added folder to one a person typed, in its place in the list; the Git tab keeps
// showing it if it did. The folder it leaves stays known.
export async function changeShown(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  folder: string,
  typed: string,
): Promise<string | null> {
  return takeTyped(
    transport,
    session,
    typed,
    (start, next) => {
      if (start.shown?.includes(folder) !== true) return 'That folder is no longer shown.'
      return next === folder ? 'done' : shownAlready(start, next)
    },
    (now, next) =>
      withShownHeads({
        ...now,
        known: knowing(now, next),
        shown: (now.shown ?? []).map((one) => (one === folder ? next : one)),
        ...(now.git === folder ? { git: next } : {}),
      }),
  )
}

// The folder of the repository the Git tab shows.
export function chosenRepository(folders: SessionFolders): string {
  return folders.git ?? folders.folder
}

// Chooses the repository the Git tab shows: the session's folder or one added to it.
export function chooseRepository(session: string, folder: string): void {
  const now = sessionFoldersOf(session)
  if (now === null) return
  if (folder !== now.folder && now.shown?.includes(folder) !== true) return
  const git = folder === now.folder ? undefined : folder
  if (now.git === git) return
  const next: SessionFolders = { ...now }
  if (git === undefined) delete next.git
  else next.git = git
  keepSessionFolders(session, next)
}

// Stops showing a folder next to the session's current one; it stays known.
export function hideFolder(session: string, folder: string): void {
  const now = sessionFoldersOf(session)
  if (now?.shown?.includes(folder) !== true) return
  const { shown, git, ...others } = now
  const rest = git === undefined || git === folder ? others : { ...others, git }
  const stillShown = shown.filter((one) => one !== folder)
  keepSessionFolders(
    session,
    withShownHeads(stillShown.length === 0 ? rest : { ...rest, shown: stillShown }),
  )
}
