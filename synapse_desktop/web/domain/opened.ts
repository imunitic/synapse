// Where a note that was opened is now: one that was renamed since is found by its id.

import type { Transport } from '../../shared/transport.ts'
import { notesWithId } from './notes.ts'
import { recentlyOpened, type Memory, type Opened } from './recent.ts'
import { schemaRoles } from './schemas.ts'

// The one note with the id, or null when there is none or more than one.
async function pathOfId(transport: Transport, id: string): Promise<string | null> {
  const [first, ...others] = await notesWithId(transport, id, await schemaRoles(transport))
  return first === undefined || others.length > 0 ? null : first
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
