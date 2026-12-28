// The changes made in a working tree, from git, without touching the repository. The working tree is
// made into a tree object from a temporary index, so nothing is committed, stashed or staged and the
// real index is left alone; the changes are the difference between a commit's tree and that one.

import { execFile, spawn } from 'node:child_process'
import {
  copyFile,
  lstat,
  mkdtemp,
  open,
  readFile,
  realpath,
  rm,
  stat,
  utimes,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, join, relative, sep } from 'node:path'
import { HostError } from '../shared/dispatch.ts'
import {
  MAX_FILE_BYTES,
  MAX_PATCH_BYTES,
  type ChangedFileBytes,
  type Commit,
  type BranchList,
  type CommitLog,
  type FolderChanges,
  type FolderPosition,
} from '../shared/changes.ts'

const TIMEOUT_MS = 60_000

interface GitResult {
  code: number
  stdout: string
  stderr: string
}

// A non-zero exit is a result. The variables that point git at another repository are not passed
// on, and the user's configuration of external diff programs and text conversions is not used: the
// diff is git's own.
const REPOSITORY_VARIABLES = ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE']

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

function gitEnvironment(env: Record<string, string>): NodeJS.ProcessEnv {
  return {
    ...Object.fromEntries(
      Object.entries(process.env).filter(([name]) => !REPOSITORY_VARIABLES.includes(name)),
    ),
    GIT_OPTIONAL_LOCKS: '0',
    GIT_TERMINAL_PROMPT: '0',
    ...env,
  }
}

function gitBytes(
  folder: string,
  args: readonly string[],
  env: Record<string, string>,
  maxBuffer: number,
): Promise<{ code: number; stdout: Buffer; stderr: string }> {
  return new Promise((resolve, reject) => {
    const child = execFile(
      'git',
      [...GIT_BASE_ARGS, ...args],
      {
        cwd: folder,
        env: gitEnvironment(env),
        timeout: TIMEOUT_MS,
        maxBuffer,
        encoding: 'buffer',
      },
      (error, stdout, errors) => {
        const stderr = errors.toString()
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

async function git(
  folder: string,
  args: readonly string[],
  env: Record<string, string> = {},
  maxBuffer = MAX_PATCH_BYTES + 1024,
): Promise<GitResult> {
  const result = await gitBytes(folder, args, env, maxBuffer)
  return { ...result, stdout: result.stdout.toString() }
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

const DIFF = ['diff', '--no-color', '--no-ext-diff', '--no-textconv', '--find-renames']

// What changed in the folder's working tree since the tree `before`. Without a path: the patch of
// the files that already existed, and the new files by path and number of lines. With a path: that
// file's patch, a new file's whole content included.
export async function changesSince(
  folder: string,
  before: string,
  path?: string,
): Promise<FolderChanges> {
  if (path?.includes('\0')) throw new HostError('bad_request', 'the path holds a NUL')
  const now = await snapshotTree(folder)
  if (now === null) return { repository: false, patch: '', added: [], head: null }
  const head = await headPosition(folder)
  if (now === before) return { repository: true, patch: '', added: [], head }
  await checkSnapshot(folder, before)
  return { repository: true, ...(await diffTrees(folder, before, now, path)), head }
}

// Refused as not found when the tree is not in the folder's repository.
async function checkSnapshot(folder: string, tree: string): Promise<void> {
  const known = await git(folder, ['cat-file', '-e', `${tree}^{tree}`])
  if (known.code !== 0) {
    throw new HostError('not_found', 'the snapshot is not in this repository any more')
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
    // The list names a file from the root of the repository, which the folder may be below.
    const pathspec = `:(top,literal)${path}`
    const one = await git(folder, [
      '--no-literal-pathspecs',
      ...DIFF,
      before,
      after,
      '--',
      pathspec,
    ])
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
// which a one-line subject does not hold; its `--shortstat` line follows them.
const LOG_FORMAT = '--format=%x1e%H%x1f%s%x1f%an%x1f%cI'

// The lines a `--shortstat` line counts: ` 3 files changed, 290 insertions(+), 93 deletions(-)`,
// either count left out when it is none.
function shortstat(text: string): { added: number; removed: number } {
  const count = (word: RegExp) => Number(word.exec(text)?.[1] ?? 0)
  return { added: count(/(\d+) insertions?\(\+\)/), removed: count(/(\d+) deletions?\(-\)/) }
}

// The commits in what `git log` printed with `LOG_FORMAT`.
function parseCommits(output: string): Commit[] {
  return output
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

function noCommit(name: string): HostError {
  return new HostError('not_found', `there is no commit ${name} in this repository`)
}

// The full id of the commit a name stands for, or null when it stands for none.
async function resolveCommit(folder: string, name: string): Promise<string | null> {
  const found = await git(folder, ['rev-parse', '--verify', '--quiet', `${name}^{commit}`])
  const id = found.stdout.trim()
  return found.code === 0 && /^[0-9a-f]+$/.test(id) ? id : null
}

// The commit a query names as a commit-ish. What git would read as an option, an excluded revision
// or a search of messages by pattern names none.
async function namedCommit(folder: string, query: string): Promise<string | null> {
  if (/^[-^:]/.test(query) || query.includes('^{/')) return null
  return resolveCommit(folder, query)
}

// Git ignores the case of letters outside ASCII in messages and authors only in a UTF-8 locale.
const SEARCH_LOCALE = { LC_ALL: 'C.UTF-8' }

// The first parents of `start`, newest first, whose message, whose author, or a path they changed
// contains the query: at most `count` of each of the three, in no order between them. git matches
// all of `--grep` and `--author` given together, so each is a search of its own.
async function matchingCommits(
  folder: string,
  query: string,
  start: string,
  count: number,
): Promise<Set<string>> {
  const walk = ['log', '--first-parent', '--no-follow', '--format=%H', '-n', String(count)]
  const text = ['--no-notes', '--no-mailmap', '--regexp-ignore-case', '--fixed-strings']
  // A path is searched by a pattern, so the query's own pattern characters are escaped. `top`
  // takes it from the root of the repository, and as it is written. Only ASCII letters match
  // in either case.
  const pattern = `:(top,icase)*${query.replace(/[*?[\\]/g, '\\$&')}*`
  const searches = await Promise.all([
    git(folder, [...walk, ...text, `--grep=${query}`, start, '--'], SEARCH_LOCALE),
    git(folder, [...walk, ...text, `--author=${query}`, start, '--'], SEARCH_LOCALE),
    git(folder, ['--no-literal-pathspecs', ...walk, start, '--', pattern]),
  ])
  const failed = searches.find((search) => search.code !== 0)
  if (failed !== undefined) {
    throw new HostError('unavailable', `git log failed: ${failed.stderr.trim()}`)
  }
  return new Set(searches.flatMap((search) => search.stdout.split('\n').filter(Boolean)))
}

// The most the list of the first parents of a branch may hold, a hash on each line.
const MAX_CHAIN_BYTES = 128 * 1024 * 1024

// The commits of a set of first parents of `start`, newest first: their order along the branch,
// which their times need not follow.
async function alongBranch(folder: string, start: string, set: Set<string>): Promise<string[]> {
  if (set.size === 0) return []
  const args = ['rev-list', '--first-parent', start, '--']
  const chain = await git(folder, args, {}, MAX_CHAIN_BYTES)
  if (chain.code !== 0) {
    throw new HostError('unavailable', `git rev-list failed: ${chain.stderr.trim()}`)
  }
  return chain.stdout.split('\n').filter((id) => set.has(id))
}

// The commits with these ids, in this order, each with the lines of the whole commit.
async function readCommits(folder: string, ids: readonly string[]): Promise<Commit[]> {
  if (ids.length === 0) return []
  const log = await git(folder, [
    'log',
    '--no-walk=unsorted',
    '--first-parent',
    '--diff-merges=first-parent',
    '--shortstat',
    '--no-color',
    LOG_FORMAT,
    ...ids,
    '--',
  ])
  if (log.code !== 0) throw new HostError('unavailable', `git log failed: ${log.stderr.trim()}`)
  return parseCommits(log.stdout)
}

// A page of the commits of HEAD that match a query, as `commitLog` pages them, and on the first
// page the commit the query names, which is not among the matches on any page.
async function searchCommits(
  folder: string,
  query: string,
  limit: number,
  before?: string,
): Promise<CommitLog> {
  const named = await namedCommit(folder, query)
  const start = await resolveCommit(folder, before ?? 'HEAD')
  if (start === null && before !== undefined) throw noCommit(before)
  let matches: string[] = []
  if (start !== null) {
    // One more than asked for says whether there are more, and two are for those left out.
    const found = await matchingCommits(folder, query, start, limit + 3)
    if (before !== undefined) found.delete(start)
    if (named !== null) found.delete(named)
    matches = await alongBranch(folder, start, found)
  }
  const first = before === undefined && named !== null ? [named] : []
  const read = await readCommits(folder, [...first, ...matches.slice(0, limit)])
  const log = { repository: true, commits: read.slice(first.length), more: matches.length > limit }
  const [head] = read
  return first.length === 0 || head === undefined ? log : { ...log, named: head }
}

// The most branches a list holds.
const MAX_BRANCHES = 500

// The local branches of the folder's repository; none outside a repository.
export async function branchList(folder: string): Promise<BranchList> {
  if (!(await inRepository(folder))) return { branches: [] }
  const found = await git(folder, [
    'for-each-ref',
    '--sort=-committerdate',
    `--count=${String(MAX_BRANCHES)}`,
    '--format=%(HEAD)%00%(committerdate:iso-strict)%00%(refname:lstrip=2)',
    'refs/heads',
  ])
  if (found.code !== 0) {
    throw new HostError('unavailable', `git for-each-ref failed: ${found.stderr.trim()}`)
  }
  const branches = found.stdout
    .split('\n')
    .filter(Boolean)
    .map((line) => {
      const [head = '', time = '', name = ''] = line.split('\0')
      return { name, time, current: head === '*' }
    })
  return { branches }
}

// Whether a query is the whole name of a local branch.
async function isBranch(folder: string, query: string): Promise<boolean> {
  const found = await git(folder, ['show-ref', '--verify', '--quiet', `refs/heads/${query}`])
  return found.code === 0
}

// The commits of HEAD, newest first along the first parent, at most `limit`; with `before`, those
// after that one. A merge is one commit of the branch; what it brought in is not listed, and its
// lines are counted against its first parent. A `query` that names a local branch lists that
// branch's commits in place of HEAD's; with any other, only those of HEAD that match it.
export async function commitLog(
  folder: string,
  limit: number,
  before?: string,
  query?: string,
): Promise<CommitLog> {
  if (before !== undefined) checkCommitId(before)
  // git reads each line of a pattern as a pattern of its own, so a query is one line.
  if (query !== undefined && /[\0\r\n]/.test(query)) {
    throw new HostError('bad_request', 'the query holds a NUL or a line break')
  }
  if (!(await inRepository(folder))) return { repository: false, commits: [], more: false }
  const branch = query !== undefined && (await isBranch(folder, query)) ? query : null
  if (query !== undefined && branch === null) return searchCommits(folder, query, limit, before)
  const tip = branch === null ? 'HEAD' : `refs/heads/${branch}`
  const head = await git(folder, ['rev-parse', '--verify', '--quiet', tip])
  if (head.code !== 0) return { repository: true, commits: [], more: false }
  // One more than asked for says whether there are more; `before` itself comes first and is dropped.
  const count = limit + 1 + (before === undefined ? 0 : 1)
  const log = await git(folder, [
    'log',
    '--first-parent',
    '--diff-merges=first-parent',
    '--shortstat',
    '--no-color',
    LOG_FORMAT,
    '-n',
    String(count),
    before ?? tip,
    '--',
  ])
  if (log.code !== 0) throw noCommit(before ?? tip)
  const commits = parseCommits(log.stdout)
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

// Git's own folder or file, whose config may hold credentials. The case does not matter, as it does
// not on the disks of macOS and Windows.
const isGitPart = (part: string) => part.toLowerCase() === '.git'

// The reason a version of a file is refused, or null when it may be read. `path` is named from the
// root of the repository.
function refuseVersion(path: string, at: string | undefined, parent: boolean): string | null {
  if (path === '') return 'the path is empty'
  if (path.startsWith('/') || /^[A-Za-z]:/.test(path)) return 'the path must be relative'
  if (path.includes('\\') || path.includes('\0')) return 'the path holds a backslash or a NUL'
  if (path.split('/').includes('..')) return 'the path must stay inside the repository'
  if (path.split('/').some(isGitPart)) return 'the path is inside .git'
  if (parent && at === undefined) return 'only a commit has a parent'
  return null
}

// The root of the working tree the folder is in; refused when there is none.
export async function repositoryRoot(folder: string): Promise<string> {
  if (!(await inRepository(folder))) {
    throw new HostError('not_found', 'the folder is not in a git repository')
  }
  const top = await git(folder, ['rev-parse', '--show-toplevel'])
  if (top.code !== 0)
    throw new HostError('unavailable', `git rev-parse failed: ${top.stderr.trim()}`)
  // Only the line's end is dropped: the name of a folder may end in a space.
  return top.stdout.replace(/\r?\n$/, '')
}

// Where a folder is, for the bar under a terminal: the repository's root and the name of its folder,
// where HEAD is, and the lines the tracked files add and remove against the last commit, staged or
// not (against the empty tree before the first commit). Untracked files are not counted. Outside a
// repository, the folder's own name and nothing else.
export async function folderPosition(folder: string): Promise<FolderPosition> {
  if (!(await inRepository(folder))) {
    return {
      repository: false,
      name: basename(folder) || folder,
      root: null,
      head: null,
      added: 0,
      removed: 0,
    }
  }
  const root = await repositoryRoot(folder)
  const head = await headPosition(folder)
  const tree = await headTree(folder)
  const lines = { added: 0, removed: 0 }
  if (tree !== null) {
    const diff = await git(folder, [...DIFF, '--shortstat', tree])
    if (diff.code !== 0)
      throw new HostError('unavailable', `git diff failed: ${diff.stderr.trim()}`)
    Object.assign(lines, shortstat(diff.stdout))
  }
  return { repository: true, name: basename(root) || root, root, head, ...lines }
}

function tooLarge(size: number): ChangedFileBytes {
  return { size, base64: null }
}

function whole(bytes: Buffer): ChangedFileBytes {
  if (bytes.length > MAX_FILE_BYTES) return tooLarge(bytes.length)
  return { size: bytes.length, base64: bytes.toString('base64') }
}

// One version of a file that is there to be read: the file on disk, or the blob of a repository.
export type FileVersion = { size: number } & ({ file: string } | { root: string; blob: string })

function missingFile(path: string): (error: unknown) => never {
  return (error) => {
    const { code } = error as NodeJS.ErrnoException
    if (code === 'ENOENT' || code === 'ENOTDIR') {
      throw new HostError('not_found', `there is no file ${path}`)
    }
    throw error
  }
}

// A file of the working tree. A symbolic link is not followed, and neither is a folder on the way
// that leads out of the repository or into `.git`.
async function fileOnDisk(root: string, path: string): Promise<FileVersion> {
  const missing = missingFile(path)
  const named = join(root, path)
  const info = await lstat(named).catch(missing)
  if (info.isSymbolicLink()) throw new HostError('forbidden', `${path} is a symbolic link`)
  const real = await realpath(named).catch(missing)
  const realRoot = await realpath(root)
  if (!real.startsWith(join(realRoot, sep))) {
    throw new HostError('forbidden', `${path} is outside the repository`)
  }
  if (relative(realRoot, real).split(sep).some(isGitPart)) {
    throw new HostError('forbidden', `${path} is inside .git`)
  }
  if (!info.isFile()) throw new HostError('not_found', `there is no file ${path}`)
  return { size: info.size, file: real }
}

// A file as a commit or a tree holds it, or as the first parent of a commit does.
async function fileInObject(
  root: string,
  path: string,
  at: string,
  parent: boolean,
): Promise<FileVersion> {
  const name = parent ? `${at}^1` : at
  const tree = await git(root, ['rev-parse', '--verify', '--quiet', `${name}^{tree}`])
  if (tree.code !== 0) throw new HostError('not_found', `there is no ${name} in this repository`)
  // `<mode> <type> <id> <size><TAB><path>`, or nothing when the tree has no such path.
  const entry = await git(root, ['ls-tree', '-z', '--long', tree.stdout.trim(), '--', path])
  if (entry.code !== 0) {
    throw new HostError('unavailable', `git ls-tree failed: ${entry.stderr.trim()}`)
  }
  const [, type, blob, size] = (entry.stdout.split('\t')[0] ?? '').split(/ +/)
  if (type !== 'blob' || blob === undefined) {
    throw new HostError('not_found', `there is no file ${path} in ${name}`)
  }
  return { size: Number(size), root, blob }
}

// Where one version of a file is: the one on disk, or with `at` the one in that commit or
// tree, or with `parent` too the one in its first parent. Nothing of its content is read.
export async function findVersion(
  folder: string,
  path: string,
  at?: string,
  parent = false,
): Promise<FileVersion> {
  const refusal = refuseVersion(path, at, parent)
  if (refusal !== null) throw new HostError('bad_request', refusal)
  if (at !== undefined) checkCommitId(at)
  const root = await repositoryRoot(folder)
  return at === undefined ? fileOnDisk(root, path) : fileInObject(root, path, at, parent)
}

// Writes a blob, of any size, to a file that is not there yet.
export async function writeBlob(root: string, blob: string, target: string): Promise<void> {
  const file = await open(target, 'wx')
  try {
    await new Promise<void>((resolve, reject) => {
      const child = spawn('git', [...GIT_BASE_ARGS, 'cat-file', 'blob', blob], {
        cwd: root,
        env: gitEnvironment({}),
        timeout: TIMEOUT_MS,
        stdio: ['ignore', file.fd, 'pipe'],
      })
      let errors = ''
      child.stderr?.on('data', (chunk: Buffer) => (errors += chunk.toString()))
      child.on('error', (error) => {
        reject(new HostError('unavailable', `git could not be run: ${error.message}`))
      })
      child.on('close', (code) => {
        if (code === 0) resolve()
        else reject(new HostError('unavailable', `git cat-file failed: ${errors.trim()}`))
      })
    })
  } finally {
    await file.close()
  }
}

// The bytes of one version of a file. A version over the limit has its size only.
export async function changedFile(
  folder: string,
  path: string,
  at?: string,
  parent = false,
): Promise<ChangedFileBytes> {
  const version = await findVersion(folder, path, at, parent)
  if (version.size > MAX_FILE_BYTES) return tooLarge(version.size)
  if ('file' in version) return whole(await readFile(version.file).catch(missingFile(path)))
  const args = ['cat-file', 'blob', version.blob]
  const blob = await gitBytes(version.root, args, {}, MAX_FILE_BYTES + 1024)
  if (blob.code !== 0) {
    throw new HostError('unavailable', `git cat-file failed: ${blob.stderr.trim()}`)
  }
  return whole(blob.stdout)
}
