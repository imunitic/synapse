// The changes of the folders a session or a run is shown in, one group for each that is in a git
// repository, each against its last commit.

import type { Transport } from '../../shared/transport.ts'
import { changeSet, type ChangeSet } from '../domain/changes.ts'
import type { SessionFolders } from './session-folders.ts'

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

type ChangesReader = Pick<Transport, 'snapshotChanges' | 'diffChanges'>

// One folder against its last commit, which is read each time since the agent may commit; null when
// the folder is not in a repository.
async function folderGroup(
  transport: ChangesReader,
  folder: string,
  onHead: (folder: string, head: string | null) => void,
): Promise<ChangeGroup | null> {
  const last = (await transport.snapshotChanges(folder)).tree
  if (last === null) return null
  const answer = await transport.diffChanges(folder, last)
  if (!answer.repository) return null
  onHead(folder, answer.head)
  return {
    id: folder,
    folder,
    set: changeSet(answer.patch, answer.added),
    origin: { folder, before: last },
  }
}

// The folder shown and then the added ones, in their order, without those in no repository.
export async function folderGroups(
  transport: ChangesReader,
  { folder, shown }: SessionFolders,
  // Told where HEAD is in a folder that was read.
  onHead: (folder: string, head: string | null) => void,
): Promise<ChangeGroup[]> {
  const groups: ChangeGroup[] = []
  for (const one of [folder, ...(shown ?? [])]) {
    const group = await folderGroup(transport, one, onHead)
    if (group !== null) groups.push(group)
  }
  return groups
}
