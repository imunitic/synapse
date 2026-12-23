// The notes opened lately, where they are now: a note that was renamed since is found by its id,
// and one that is gone is left out. What is found is kept, so that each note is looked for once.

import type { Transport } from '../../shared/transport.ts'
import { listNotes, notesWithId } from './notes.ts'
import { keepOpened, recentlyOpened, type Memory, type Opened } from './recent.ts'
import { schemaRoles } from './schemas.ts'

// The one note with the id, or null when there is none or more than one.
async function pathOfId(transport: Transport, id: string): Promise<string | null> {
  const [first, ...others] = await notesWithId(transport, id, await schemaRoles(transport))
  return first === undefined || others.length > 0 ? null : first
}

// The entries whose path is gone, by that path, with where the note is now.
async function movedPaths(
  transport: Transport,
  kept: readonly Opened[],
): Promise<Map<string, string | null>> {
  const paths = new Set(await listNotes(transport))
  // The CLI lists no notes, and reports no error, when the vault's folder is missing.
  if (paths.size === 0) return new Map()
  const gone = kept.filter(({ path }) => !paths.has(path))
  return new Map(
    await Promise.all(
      gone.map(async ({ path, id }): Promise<[string, string | null]> => [
        path,
        id === null ? null : await pathOfId(transport, id),
      ]),
    ),
  )
}

// The entries as they were kept when the vault cannot be read.
export async function openedNow(transport: Transport, memory?: Memory | null): Promise<Opened[]> {
  const kept = recentlyOpened(Infinity, memory)
  if (kept.length === 0) return kept
  const moved = await movedPaths(transport, kept).catch(() => new Map<string, string | null>())
  // Read again, since a note may have been opened while the vault was asked.
  const latest = recentlyOpened(Infinity, memory)
  if (moved.size === 0) return latest
  const seen = new Set<string>()
  const now = latest.flatMap(({ path, id }) => {
    const current = moved.has(path) ? moved.get(path) : path
    if (current === null || current === undefined || seen.has(current)) return []
    seen.add(current)
    return [{ path: current, id }]
  })
  keepOpened(now, memory)
  return now
}

// Where the note that was opened at this path is now, or null. The id is the one the note had when
// it was last read, or null when it was not; then the notes opened lately are asked for it.
export async function movedTo(
  transport: Transport,
  { path, id: lastId }: Opened,
  memory?: Memory | null,
): Promise<string | null> {
  const kept = recentlyOpened(Infinity, memory).find((note) => note.path === path)
  const id = lastId ?? kept?.id ?? null
  const now = id === null ? null : await pathOfId(transport, id)
  // Still at its path, so it could not be read for another reason.
  return now === path ? null : now
}
