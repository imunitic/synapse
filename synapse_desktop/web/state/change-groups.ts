// The changes of one folder that is looked at, from the snapshot its comparison starts at. A start
// that has the commit it was taken with is first moved past the commits that came in from the default
// branch of the remote since then, so that what they changed is not a change of the session or the
// run.

import type { Commit, Incoming } from '../../shared/changes.ts'
import type { Transport } from '../../shared/transport.ts'
import { baseName, changeSet, type ChangeSet, type ChangesBase } from '../domain/changes.ts'
import type { Baseline } from './change-baselines.ts'
import type { ShownFolder } from './run-repositories.ts'

// The changes of one repository of what is looked at.
export interface ChangeGroup {
  // The folder, which names the group.
  id: string
  // The folder's own name, for its heading.
  name: string
  folder: string
  set: ChangeSet
  // What the changes are between, for reading a file's content: two trees, or a tree and the working
  // tree now when after is null. before is the start as moved.
  origin: { folder: string; before: string; after: string | null }
  // The commits the changes leave out: the short name of the branch they came in from, which is null
  // when the start is not moved, how many there are, and the newest of them.
  from: string | null
  count: number
  commits: Commit[]
}

type GroupTransport = Pick<Transport, 'snapshotChanges' | 'diffChanges' | 'incomingChanges'>

// The start of a comparison that leaves out no commits.
function unmoved(before: string): Incoming {
  return { before, from: null, count: 0, commits: [] }
}

function groupOf(
  folder: string,
  set: ChangeSet,
  { before, from, count, commits }: Incoming,
  after: string | null,
): ChangeGroup {
  return {
    id: folder,
    name: baseName(folder),
    folder,
    set,
    origin: { folder, before, after },
    from,
    count,
    commits,
  }
}

// One folder of a session against its baseline, or against its last commit, which has no commits to
// leave out; null when the folder is not in a repository. The position HEAD is at is passed to
// follow.
export async function sessionGroup(
  transport: GroupTransport,
  folder: string,
  { tree, mergeBase }: Pick<Baseline, 'mergeBase'> & { tree: string },
  base: ChangesBase,
  follow: (head: string | null) => void,
): Promise<ChangeGroup | null> {
  let start: Incoming
  if (base === 'commit') {
    // The last commit is read each time, since the agent may commit.
    const head = (await transport.snapshotChanges(folder, 'head')).tree
    if (head === null) return null
    start = unmoved(head)
  } else {
    start =
      typeof mergeBase === 'string'
        ? await transport.incomingChanges(folder, tree, mergeBase)
        : unmoved(tree)
  }
  const answer = await transport.diffChanges(folder, start.before)
  if (!answer.repository) return null
  follow(answer.head)
  return groupOf(folder, changeSet(answer.patch, answer.added), start, null)
}

// The start of a run's folder moved past the incoming commits: up to the commit kept with the tree
// compared with, which is named too, or up to where HEAD is now when the comparison is with the
// working tree. Without the commit of either end, it stays.
async function runStart(
  transport: GroupTransport,
  { folder, start, since, until }: ShownFolder,
  after: string | null,
): Promise<Incoming> {
  if (since === null) return unmoved(start)
  if (after === null) return transport.incomingChanges(folder, start, since)
  if (until === null) return unmoved(start)
  return transport.incomingChanges(folder, start, since, until, after)
}

// One folder of a run from its start to the tree after, or to the working tree now when that is null;
// null when the folder is not in a repository.
export async function runGroup(
  transport: GroupTransport,
  shown: ShownFolder,
  after: string | null,
): Promise<ChangeGroup | null> {
  const { folder } = shown
  const start = await runStart(transport, shown, after)
  const answer =
    after === null
      ? await transport.diffChanges(folder, start.before)
      : await transport.diffChanges(folder, start.before, undefined, after)
  if (!answer.repository) return null
  return groupOf(folder, changeSet(answer.patch, answer.added), start, after)
}
