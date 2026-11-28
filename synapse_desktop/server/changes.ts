// The changes made in a working tree, from git, without touching the repository. A snapshot is the
// tree object made from a temporary index, so nothing is committed, stashed or staged and the real
// index is left alone; the changes are the difference between two snapshots.

import { execFile } from 'node:child_process'
import { copyFile, mkdtemp, rm, stat, utimes } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { HostError } from '../shared/dispatch.ts'
import {
  MAX_PATCH_BYTES,
  type Commit,
  type CommitLog,
  type FolderChanges,
  type Incoming,
} from '../shared/changes.ts'

const TIMEOUT_MS = 60_000

interface GitResult {
  code: number
  stdout: string
  stderr: string
}

// A non-zero exit is a result. The variables that point git at another repository, index or
// configuration file are not passed on, and the user's configuration of external diff programs and
// text conversions is not used: the diff is git's own.
const REPOSITORY_VARIABLES = ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_CONFIG']

// The words every git command of the host starts with: no pager, paths as they are, no fsmonitor
// daemon started on the app's behalf, and no path read as a pattern.
export const GIT_BASE_ARGS = [
  '--no-pager',
  '-c',
  'core.quotepath=off',
  '-c',
  'core.fsmonitor=false',
  '--literal-pathspecs',
] as const

function git(
  folder: string,
  args: readonly string[],
  env: Record<string, string> = {},
): Promise<GitResult> {
  return new Promise((resolve, reject) => {
    const child = execFile(
      'git',
      [...GIT_BASE_ARGS, ...args],
      {
        cwd: folder,
        env: {
          ...Object.fromEntries(
            Object.entries(process.env).filter(([name]) => !REPOSITORY_VARIABLES.includes(name)),
          ),
          GIT_OPTIONAL_LOCKS: '0',
          GIT_TERMINAL_PROMPT: '0',
          ...env,
        },
        timeout: TIMEOUT_MS,
        maxBuffer: MAX_PATCH_BYTES + 1024,
      },
      (error, stdout, stderr) => {
        if (error === null) resolve({ code: 0, stdout, stderr })
        else if (typeof error.code === 'number') resolve({ code: error.code, stdout, stderr })
        else if ('code' in error && error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER') {
          reject(new HostError('too_large', 'the changes are too large to show'))
        } else reject(new HostError('unavailable', `git could not be run: ${error.message}`))
      },
    )
    // Git is given nothing to read, and never waits for it.
    child.stdin?.end()
  })
}

// The temporary index starts as a copy of the real one, so that only what changed is read again. It
// keeps the real index's time: git trusts an entry that has the size and the time of its file only
// when the entry is older than the index, and a copy that looked newer would make it trust an entry
// of a file that was written again, with the same size, in the second the index was.
async function copyIndex(from: string, to: string): Promise<void> {
  try {
    const info = await stat(from)
    await copyFile(from, to)
    await utimes(to, info.atime, info.mtime)
  } catch {
    // There is no index yet: the temporary one starts empty.
  }
}

// The id of the tree the working tree is now, or null when the folder is not in a git
// repository. `add -A` brings the temporary index to the working tree: new files in, deleted files
// out, ignored files left out.
export async function snapshotTree(folder: string): Promise<string | null> {
  const there = await stat(folder).catch(() => null)
  if (there === null || !there.isDirectory()) {
    throw new HostError('not_found', 'the folder is not there')
  }
  const inside = await git(folder, ['rev-parse', '--is-inside-work-tree'])
  if (inside.code !== 0 || inside.stdout.trim() !== 'true') return null
  const gitDir = await git(folder, ['rev-parse', '--absolute-git-dir'])
  if (gitDir.code !== 0) return null
  const scratch = await mkdtemp(join(tmpdir(), 'synapse-changes-'))
  try {
    const index = join(scratch, 'index')
    await copyIndex(join(gitDir.stdout.trim(), 'index'), index)
    const env = { GIT_INDEX_FILE: index }
    const added = await git(folder, ['add', '-A'], env)
    if (added.code !== 0) {
      throw new HostError('unavailable', `git add failed: ${added.stderr.trim()}`)
    }
    const tree = await git(folder, ['write-tree'], env)
    if (tree.code !== 0) {
      throw new HostError('unavailable', `git write-tree failed: ${tree.stderr.trim()}`)
    }
    return tree.stdout.trim()
  } finally {
    await rm(scratch, { recursive: true, force: true })
  }
}

// The files of `git diff --numstat -z`, each as `added<TAB>removed<TAB>path` ending in a NUL.
function addedFiles(numstat: string): { path: string; lines: number | null }[] {
  return numstat
    .split('\0')
    .filter((record) => record !== '')
    .map((record) => {
      const [lines, , ...rest] = record.split('\t')
      return { path: rest.join('\t'), lines: lines === '-' ? null : Number(lines) }
    })
}

// The tree of the last commit, the empty tree when there is none, or null when the folder is not in a
// git repository: what everything that is not committed is a change against.
export async function headTree(folder: string): Promise<string | null> {
  const there = await stat(folder).catch(() => null)
  if (there === null || !there.isDirectory()) {
    throw new HostError('not_found', 'the folder is not there')
  }
  const inside = await git(folder, ['rev-parse', '--is-inside-work-tree'])
  if (inside.code !== 0 || inside.stdout.trim() !== 'true') return null
  const head = await git(folder, ['rev-parse', '--verify', '--quiet', 'HEAD^{tree}'])
  if (head.code === 0 && head.stdout.trim() !== '') return head.stdout.trim()
  // No commit yet: git writes the empty tree, whatever hash the repository uses.
  const empty = await git(folder, ['mktree'])
  return empty.code === 0 ? empty.stdout.trim() : null
}

// Where HEAD is: the name of the branch checked out, also before its first commit; the id of the
// commit when HEAD is detached; null when the folder is not in a git repository or HEAD is neither.
export async function headPosition(folder: string): Promise<string | null> {
  const branch = await git(folder, ['symbolic-ref', '--quiet', '--short', 'HEAD'])
  if (branch.code === 0 && branch.stdout.trim() !== '') return branch.stdout.trim()
  const commit = await git(folder, ['rev-parse', '--verify', '--quiet', 'HEAD'])
  if (commit.code === 0 && commit.stdout.trim() !== '') return commit.stdout.trim()
  return null
}

// The commit where HEAD meets the default branch of the remote `origin`, which
// `refs/remotes/origin/HEAD` points at; null when git names none, as outside a repository, without
// that ref, before the first commit or when the two histories share no commit.
export async function mergeBase(folder: string): Promise<string | null> {
  const base = await git(folder, ['merge-base', 'HEAD', 'refs/remotes/origin/HEAD'])
  return base.code === 0 && base.stdout.trim() !== '' ? base.stdout.trim() : null
}

const DIFF = ['diff', '--no-color', '--no-ext-diff', '--no-textconv', '--find-renames']

// What changed in the folder's working tree since the snapshot `before`, or, with `after`, from
// the snapshot `before` to the snapshot `after`, without reading the working tree. Without a path:
// the patch of the files that already existed, and the new files by path and number of lines. With
// a path: that file's patch, a new file's whole content included.
export async function changesSince(
  folder: string,
  before: string,
  path?: string,
  after?: string,
): Promise<FolderChanges> {
  if (path?.includes('\0')) throw new HostError('bad_request', 'the path holds a NUL')
  let to: string
  if (after === undefined) {
    const now = await snapshotTree(folder)
    if (now === null) return { repository: false, patch: '', added: [], head: null }
    to = now
  } else {
    if (!(await inRepository(folder))) {
      return { repository: false, patch: '', added: [], head: null }
    }
    await checkSnapshot(folder, after)
    to = after
  }
  const head = await headPosition(folder)
  if (to === before) return { repository: true, patch: '', added: [], head }
  await checkSnapshot(folder, before)
  return { repository: true, ...(await diffTrees(folder, before, to, path)), head }
}

// Refused as not found when the tree is not in the folder's repository, as after a `git gc` that
// removed a snapshot nothing kept.
async function checkSnapshot(folder: string, tree: string): Promise<void> {
  const known = await git(folder, ['cat-file', '-e', `${tree}^{tree}`])
  if (known.code !== 0) {
    throw new HostError('not_found', 'the snapshot is not in this repository any more')
  }
}

// Where the app pins a snapshot, under `refs/synapse/`:
// `desktop/<execution-id>/<folder-key>/(start|end)`. Checked again here, so that nothing else is
// ever written.
const PIN_REF = /^desktop\/[A-Za-z0-9_-]{1,64}\/[A-Za-z0-9_-]{1,64}\/(start|end)$/

function pinnedRef(ref: string): string {
  if (!PIN_REF.test(ref)) throw new HostError('bad_request', `'${ref}' is not a snapshot ref`)
  return `refs/synapse/${ref}`
}

// Pins the snapshot `tree` as `refs/synapse/<ref>`, which keeps it through `git gc`. A ref outside
// `refs/heads/` and `refs/tags/` is not a branch or a tag, and a normal push does not send it. The
// folder must be the root of its repository.
export async function pinSnapshot(folder: string, ref: string, tree: string): Promise<void> {
  const name = pinnedRef(ref)
  if (!(await inRepository(folder))) {
    throw new HostError('bad_request', 'the folder is not in a git repository')
  }
  const prefix = await git(folder, ['rev-parse', '--show-prefix'])
  if (prefix.code !== 0 || prefix.stdout.trim() !== '') {
    throw new HostError('bad_request', 'the folder is not the root of a git repository')
  }
  await checkSnapshot(folder, tree)
  const pinned = await git(folder, ['update-ref', name, tree])
  if (pinned.code !== 0) {
    throw new HostError('unavailable', `git update-ref failed: ${pinned.stderr.trim()}`)
  }
}

// Deletes the ref a snapshot was pinned as; a ref that is not there is not an error.
export async function unpinSnapshot(folder: string, ref: string): Promise<void> {
  const name = pinnedRef(ref)
  if (!(await inRepository(folder))) return
  const there = await git(folder, ['rev-parse', '--verify', '--quiet', name])
  if (there.code !== 0) return
  const unpinned = await git(folder, ['update-ref', '-d', name])
  if (unpinned.code !== 0) {
    throw new HostError('unavailable', `git update-ref -d failed: ${unpinned.stderr.trim()}`)
  }
}

// What changed from the tree `before` to the tree `after`. Without a path: the patch of the files
// that already existed, and the new files by path and number of lines. With a path: that file's
// patch, a new file's whole content included.
async function diffTrees(
  folder: string,
  before: string,
  after: string,
  path?: string,
): Promise<{ patch: string; added: { path: string; lines: number | null }[] }> {
  if (path !== undefined) {
    const one = await git(folder, [...DIFF, before, after, '--', path])
    if (one.code !== 0) throw new HostError('unavailable', `git diff failed: ${one.stderr.trim()}`)
    return { patch: one.stdout, added: [] }
  }
  const [patch, numstat] = await Promise.all([
    git(folder, [...DIFF, '--diff-filter=a', before, after]),
    git(folder, [...DIFF, '--numstat', '-z', '--diff-filter=A', before, after]),
  ])
  if (patch.code !== 0 || numstat.code !== 0) {
    throw new HostError(
      'unavailable',
      `git diff failed: ${(patch.stderr || numstat.stderr).trim()}`,
    )
  }
  return { patch: patch.stdout, added: addedFiles(numstat.stdout) }
}

// A commit named by a page: hexadecimal only, so that git never reads it as an option.
const COMMIT_ID = /^[0-9a-f]{7,64}$/

function checkCommitId(id: string): void {
  if (!COMMIT_ID.test(id)) throw new HostError('bad_request', `'${id}' is not a commit`)
}

// Whether the folder is in a git repository; refused when the folder is not there.
async function inRepository(folder: string): Promise<boolean> {
  const there = await stat(folder).catch(() => null)
  if (there === null || !there.isDirectory()) {
    throw new HostError('not_found', 'the folder is not there')
  }
  const inside = await git(folder, ['rev-parse', '--is-inside-work-tree'])
  return inside.code === 0 && inside.stdout.trim() === 'true'
}

// The fields of a commit in `git log`, after a record separator and separated by unit separators,
// which a one-line subject does not hold; with `--shortstat`, that line follows them.
const LOG_FORMAT = '--format=%x1e%H%x1f%s%x1f%an%x1f%cI'

// A log whose commits `listedCommits` reads, without their lines: it reads no file's contents.
const LOG = ['log', '--no-color', LOG_FORMAT]

// A log that counts each commit's lines too, a merge's against its first parent.
const COUNTED_LOG = [...LOG, '--diff-merges=first-parent', '--shortstat']

// The lines a `--shortstat` line counts: ` 3 files changed, 290 insertions(+), 93 deletions(-)`,
// either count left out when it is none.
function shortstat(text: string): { added: number; removed: number } {
  const count = (word: RegExp) => Number(word.exec(text)?.[1] ?? 0)
  return { added: count(/(\d+) insertions?\(\+\)/), removed: count(/(\d+) deletions?\(-\)/) }
}

// The commits a `LOG` or `COUNTED_LOG` command printed.
function listedCommits(stdout: string): Commit[] {
  return stdout
    .split('\x1e')
    .filter((record) => record.trim() !== '')
    .map((record) => {
      const newline = record.indexOf('\n')
      const fields = newline === -1 ? record : record.slice(0, newline)
      const stat = newline === -1 ? '' : record.slice(newline + 1)
      const [hash = '', subject = '', author = '', time = ''] = fields.split('\x1f')
      return { hash, subject, author, time, ...shortstat(stat) }
    })
}

// The commits of HEAD, newest first along the first parent, at most `limit`; with `before`, those
// after that one. A merge is one commit of the branch; what it brought in is not listed, and its
// lines are counted against its first parent.
export async function commitLog(
  folder: string,
  limit: number,
  before?: string,
): Promise<CommitLog> {
  if (before !== undefined) checkCommitId(before)
  if (!(await inRepository(folder))) return { repository: false, commits: [], more: false }
  const head = await git(folder, ['rev-parse', '--verify', '--quiet', 'HEAD'])
  if (head.code !== 0) return { repository: true, commits: [], more: false }
  // One more than asked for says whether there are more; `before` itself comes first and is dropped.
  const count = limit + 1 + (before === undefined ? 0 : 1)
  const log = await git(folder, [
    ...COUNTED_LOG,
    '--first-parent',
    '-n',
    String(count),
    before ?? 'HEAD',
    '--',
  ])
  if (log.code !== 0) {
    throw new HostError('not_found', `there is no commit ${before ?? 'HEAD'} in this repository`)
  }
  const commits = listedCommits(log.stdout)
  const listed = before === undefined ? commits : commits.slice(1)
  return { repository: true, commits: listed.slice(0, limit), more: listed.length > limit }
}

// What a commit changed against its first parent, or against the empty tree for the first commit
// of a repository. Without a path: the patch of the files that already existed, and the new files
// by path and number of lines; with a path, that file's whole patch.
export async function commitChanges(
  folder: string,
  commit: string,
  path?: string,
): Promise<FolderChanges> {
  checkCommitId(commit)
  if (path?.includes('\0')) throw new HostError('bad_request', 'the path holds a NUL')
  if (!(await inRepository(folder))) return { repository: false, patch: '', added: [], head: null }
  const tree = await git(folder, ['rev-parse', '--verify', '--quiet', `${commit}^{commit}^{tree}`])
  if (tree.code !== 0) {
    throw new HostError('not_found', `there is no commit ${commit} in this repository`)
  }
  const parent = await git(folder, ['rev-parse', '--verify', '--quiet', `${commit}^1^{tree}`])
  let before = parent.stdout.trim()
  if (parent.code !== 0 || before === '') {
    // The first commit: git writes the empty tree, whatever hash the repository uses.
    const empty = await git(folder, ['mktree'])
    if (empty.code !== 0) throw new HostError('unavailable', 'git could not make the empty tree')
    before = empty.stdout.trim()
  }
  const changes = await diffTrees(folder, before, tree.stdout.trim(), path)
  return { repository: true, ...changes, head: await headPosition(folder) }
}

// The most commits a moved snapshot lists; the count is of all of them.
const MAX_INCOMING_COMMITS = 200

// Keeps a git command in a partial clone from fetching what the repository lacks: the command fails
// instead. A git that does not know the variable fetches.
const NO_FETCH = { GIT_NO_LAZY_FETCH: '1' }

// The full id of the commit `id` names, or null when the repository holds no such commit.
async function heldCommit(folder: string, id: string): Promise<string | null> {
  const held = await git(folder, ['rev-parse', '--verify', '--quiet', `${id}^{commit}`], NO_FETCH)
  return held.code === 0 && held.stdout.trim() !== '' ? held.stdout.trim() : null
}

// The newest commit both histories hold; null when they share none.
async function commonCommit(folder: string, one: string, other: string): Promise<string | null> {
  const base = await git(folder, ['merge-base', one, other])
  return base.code === 0 && base.stdout.trim() !== '' ? base.stdout.trim() : null
}

// Whether git's configuration, in any of its files, defines a merge driver. A merge would run it in
// the working tree, with temporary files there. An answer other than "none" counts as one.
async function mayRunMergeDriver(folder: string): Promise<boolean> {
  const drivers = await git(folder, ['config', '--get-regexp', '^merge\\..+\\.driver$'])
  return drivers.code !== 1
}

// What a git command gave, for one whose output outgrows what is read only when the answer is no,
// as with the conflicts of a merge or the objects a repository lacks: null then.
async function unlessTooLarge(run: Promise<GitResult>): Promise<GitResult | null> {
  try {
    return await run
  } catch (error) {
    if (error instanceof HostError && error.code === 'too_large') return null
    throw error
  }
}

// The author, committer and time of the commits a merge is made from. They are fixed, so that the
// same trees give the same objects each time, and no identity of the user is needed.
const MERGE_COMMIT_ENV = {
  GIT_AUTHOR_NAME: 'Synapse',
  GIT_AUTHOR_EMAIL: 'synapse@localhost',
  GIT_AUTHOR_DATE: '@0 +0000',
  GIT_COMMITTER_NAME: 'Synapse',
  GIT_COMMITTER_EMAIL: 'synapse@localhost',
  GIT_COMMITTER_DATE: '@0 +0000',
}

// A commit of `tree` that no ref points at; null when git cannot make it.
async function looseCommit(folder: string, tree: string, parent?: string): Promise<string | null> {
  const parents = parent === undefined ? [] : ['-p', parent]
  const made = await git(folder, ['commit-tree', tree, ...parents, '-m', 'merge'], {
    ...MERGE_COMMIT_ENV,
    ...NO_FETCH,
  })
  return made.code === 0 ? made.stdout.trim() : null
}

// The tree `ours` with what changed from the tree `base` to the tree `theirs` merged into it; null
// when that conflicts or fails. `git merge-tree` merges commits and finds their common ancestor
// itself, so each tree gets a commit, those of `ours` and `theirs` as children of that of `base`.
async function mergedTree(
  folder: string,
  base: string,
  ours: string,
  theirs: string,
): Promise<string | null> {
  const root = await looseCommit(folder, base)
  if (root === null) return null
  const [left, right] = await Promise.all([
    looseCommit(folder, ours, root),
    looseCommit(folder, theirs, root),
  ])
  if (left === null || right === null) return null
  // Renormalizing would run the content filters git is configured with, in the working tree. A merge
  // that conflicts prints a tree too: only the exit status says whether there is one to use.
  const args = ['-c', 'merge.renormalize=false', 'merge-tree', '--write-tree', left, right]
  const merged = await unlessTooLarge(git(folder, args, NO_FETCH))
  return merged?.code === 0 ? merged.stdout.trim() : null
}

// Whether the repository holds the contents of every file that `tree` has and `other` has not, as a
// partial clone may not: a merge takes a file changed on one side only without reading it. Only
// what is missing is printed, and listing it fetches nothing.
async function holdsContents(folder: string, tree: string, other: string): Promise<boolean> {
  const missing = await unlessTooLarge(
    git(folder, ['rev-list', '--objects', '--quiet', '--missing=print', tree, `^${other}`, '--']),
  )
  return missing?.code === 0 && !/^\?/m.test(missing.stdout)
}

// The part of the default branch's history that a starting snapshot is moved over: what changed from
// the commit `base` to the commit `to`. `range` names the commits that are left out, for git.
interface Span {
  base: string
  to: string
  range: string
}

// The span from `start`, where the default branch met HEAD at the start, to `end`, where it meets it
// at the point compared with; null when there is nothing to move over, or no telling.
//
// Where `end` does not follow `start`, the branch has gone back or been rewritten, and the snapshot
// is moved back only over commits that what is compared no longer holds: over those it holds, the
// diff would show them as its own changes. With `tree`, the working tree a run ended with, that tree
// says what is held; without it HEAD does. A tree that has the lines of the commits up to `start`
// another way lets go of them when it holds what the branch added up to `end`.
async function incomingSpan(
  folder: string,
  start: string,
  end: string,
  tree?: string,
): Promise<Span | null> {
  const moved = (to: string): Span => ({ base: start, to, range: `${start}...${to}` })
  const common = await commonCommit(folder, start, end)
  if (common === start) return moved(end)
  let to = end
  if (tree === undefined) {
    // The newest commit of the start's history that HEAD holds: nothing before it is gone back over.
    const kept = await commonCommit(folder, start, 'HEAD')
    if (kept !== null && (await commonCommit(folder, end, kept)) === end) to = kept
    if (kept !== start) return moved(to)
  } else {
    if (common === null) return moved(end)
    // The tree holds what the commits up to `commit` changed when merging that into it changes
    // nothing.
    const withChangesOf = (commit: string) =>
      mergedTree(folder, `${common}^{tree}`, tree, `${commit}^{tree}`)
    const merged = await withChangesOf(start)
    if (merged === null) {
      // With nothing added up to `end` there is no telling.
      return common !== end && (await withChangesOf(end)) === tree ? moved(end) : null
    }
    if (merged !== tree) return moved(end)
  }
  // What is compared holds the start's commits: only what `to` adds to them is left out.
  const base = await commonCommit(folder, start, to)
  return base === null || base === to ? null : { base, to, range: `${start}..${to}` }
}

// Moves the snapshot `before` past the commits that came in from the default branch of the remote
// `origin`: what changed from the commit `since` to the commit `until` is merged into it, so that a
// diff against the result does not hold those changes. Without `until` it is where HEAD meets that
// branch now. `after` is the tree compared with, when that is not the working tree. The commits are
// the ones one of the two has and the other has not, so that going back to an earlier commit counts
// too; where what is compared still holds the commits of `since`, only those added to them are moved
// over and counted. Nothing is moved without `origin/HEAD`, when there is nothing to move over or no
// telling, when a commit is missing, when a merge driver is configured, when the merge into `before`
// conflicts or fails, as with a git older than 2.38, or when the result would need file contents a
// partial clone has not fetched.
// Only git objects are written. The commits are listed without their lines, which are 0.
export async function incomingSnapshot(
  folder: string,
  before: string,
  since: string,
  until?: string,
  after?: string,
): Promise<Incoming> {
  checkCommitId(since)
  if (until !== undefined) checkCommitId(until)
  const unmoved: Incoming = { before, from: null, count: 0, commits: [] }
  if (!(await inRepository(folder))) return unmoved
  const branch = await git(folder, [
    'symbolic-ref',
    '--quiet',
    '--short',
    'refs/remotes/origin/HEAD',
  ])
  if (branch.code !== 0) return unmoved
  const to = until ?? (await mergeBase(folder))
  if (to === null) return unmoved
  const [start, end] = await Promise.all([heldCommit(folder, since), heldCommit(folder, to)])
  if (start === null || end === null || start === end) return unmoved
  if (await mayRunMergeDriver(folder)) return unmoved
  const span = await incomingSpan(folder, start, end, after)
  if (span === null) return unmoved
  const moved = await mergedTree(folder, `${span.base}^{tree}`, before, `${span.to}^{tree}`)
  if (moved === null || !(await holdsContents(folder, moved, before))) return unmoved
  const [count, log] = await Promise.all([
    git(folder, ['rev-list', '--count', span.range, '--']),
    git(folder, [...LOG, '-n', String(MAX_INCOMING_COMMITS), span.range, '--']),
  ])
  if (count.code !== 0 || log.code !== 0) {
    throw new HostError('unavailable', `git log failed: ${(count.stderr || log.stderr).trim()}`)
  }
  return {
    before: moved,
    from: branch.stdout.trim(),
    count: Number(count.stdout.trim()),
    commits: listedCommits(log.stdout),
  }
}
