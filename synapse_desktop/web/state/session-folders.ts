// The folder each terminal session and each run's page shows, which its changes and commits are read
// from, with the folders it has been in and those shown next to it, by the id of the session or the
// run. A run's is the one it works in until another is typed. Kept for the life of the tab, so that a
// page that is loaded again still has them.

import type { Transport } from '../../shared/transport.ts'

export interface SessionFolders {
  // The folder shown: the one the session or the run works in, unless another was typed.
  folder: string
  // Where HEAD is in it: a branch, or a commit when HEAD is detached; null until the changes are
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

export function sessionFoldersOf(session: string): SessionFolders | null {
  return kept.get(session) ?? readAll()[session] ?? null
}

export function keepSessionFolders(session: string, folders: SessionFolders | null): void {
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
}

// Told when a session's folders are kept or dropped; the way to stop is what this returns.
export function onSessionFoldersChange(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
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

// The sessions whose folders are being changed, so that one is changed at a time.
const changing = new Set<string>()

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// Changes a session's folders with a folder a person typed, once the host says it is in a git
// repository. check says why the folder cannot be taken, and change gives the folders with it. Null
// when it is done, and otherwise why it is not.
async function takeTyped(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  typed: string,
  check: (start: SessionFolders, folder: string) => string | null | 'done',
  change: (now: SessionFolders, folder: string, head: string | null) => SessionFolders,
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
    if (tree === null) return 'That folder is not in a git repository.'
    // Let go when the folder was changed meanwhile.
    const now = sessionFoldersOf(session)
    if (now?.folder !== start.folder) return 'The folder was changed meanwhile.'
    keepSessionFolders(session, change(now, folder, head))
    return null
  } catch (error) {
    return messageOf(error)
  } finally {
    changing.delete(session)
  }
}

// Moves a session to the folder a person typed. The folder it leaves stays known.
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
      return {
        folder,
        head,
        ...(now.source === undefined ? {} : { source: now.source }),
        ...(now.harness === undefined ? {} : { harness: now.harness }),
        known: [...known, now.folder],
        ...(shown.length === 0 ? {} : { shown }),
      }
    },
  )
}

// Shows another folder next to the session's current one.
export async function showFolder(
  transport: Pick<Transport, 'snapshotChanges'>,
  session: string,
  typed: string,
): Promise<string | null> {
  return takeTyped(
    transport,
    session,
    typed,
    (start, folder) => {
      if (start.folder === folder) return 'That is the folder shown already.'
      return start.shown?.includes(folder) === true ? 'That folder is shown already.' : null
    },
    (now, folder) => {
      const known = now.known ?? []
      return {
        ...now,
        known: known.includes(folder) ? known : [...known, folder],
        shown: [...(now.shown ?? []), folder],
      }
    },
  )
}

// Stops showing a folder next to the session's current one; it stays known.
export function hideFolder(session: string, folder: string): void {
  const now = sessionFoldersOf(session)
  if (now?.shown?.includes(folder) !== true) return
  const { shown, ...rest } = now
  const stillShown = shown.filter((one) => one !== folder)
  keepSessionFolders(session, stillShown.length === 0 ? rest : { ...rest, shown: stillShown })
}
