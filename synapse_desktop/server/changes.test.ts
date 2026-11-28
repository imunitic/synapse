import { execFileSync } from 'node:child_process'
import { mkdir, mkdtemp, readdir, readFile, rm, stat, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  changesSince,
  commitChanges,
  commitLog,
  GIT_BASE_ARGS,
  headPosition,
  headTree,
  incomingSnapshot,
  mergeBase,
  pinSnapshot,
  snapshotTree,
  unpinSnapshot,
} from './changes.ts'

const IDENTITY = {
  GIT_AUTHOR_NAME: 'A',
  GIT_AUTHOR_EMAIL: 'a@example.com',
  GIT_COMMITTER_NAME: 'A',
  GIT_COMMITTER_EMAIL: 'a@example.com',
}

let dir: string

function git(...args: string[]): string {
  return execFileSync('git', args, { cwd: dir, env: { ...process.env, ...IDENTITY } }).toString()
}

// The branch `git init` checked out, which the user's configuration may name.
function branch(): string {
  return git('symbolic-ref', '--short', 'HEAD').trim()
}

async function put(name: string, text: string): Promise<void> {
  await mkdir(join(dir, name, '..'), { recursive: true })
  await writeFile(join(dir, name), text)
}

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-changes-test-'))
  git('init', '-q')
  await put('a.txt', 'one\ntwo\nthree\n')
  await put('gone.txt', 'bye\n')
  await put('.gitignore', 'ignored.log\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'first')
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

describe('git', () => {
  it('never starts an fsmonitor daemon', () => {
    const at = GIT_BASE_ARGS.findIndex(
      (word, i) => word === '-c' && GIT_BASE_ARGS[i + 1] === 'core.fsmonitor=false',
    )
    expect(at).toBeGreaterThanOrEqual(0)
  })
})

describe('snapshotTree', () => {
  it('is the id of a tree, and the same while nothing changes', async () => {
    const first = await snapshotTree(dir)
    expect(first).toMatch(/^[0-9a-f]{40}$/)
    expect(await snapshotTree(dir)).toBe(first)
    await put('a.txt', 'changed\n')
    expect(await snapshotTree(dir)).not.toBe(first)
  })

  it('leaves the repository as it was: no commit, no stash, the real index untouched', async () => {
    await put('a.txt', 'changed\n')
    await put('new.txt', 'new\n')
    const head = git('rev-parse', 'HEAD')
    const status = git('status', '--porcelain=v1')
    const index = await readFile(join(dir, '.git', 'index'))
    await snapshotTree(dir)
    expect(git('rev-parse', 'HEAD')).toBe(head)
    expect(git('status', '--porcelain=v1')).toBe(status)
    expect(git('stash', 'list')).toBe('')
    expect((await readFile(join(dir, '.git', 'index'))).equals(index)).toBe(true)
  })

  it('sees a file written again with the same size in the second of the last commit', async () => {
    // The file is rewritten at once, in the second the index was written, and the snapshot is taken
    // after that second: the copy of the index must not look newer than the index it is a copy of.
    await put('a.txt', 'one\nTWO\nthree\n')
    await new Promise((resolve) => setTimeout(resolve, 1200))
    const tree = (await snapshotTree(dir))!
    expect(git('show', `${tree}:a.txt`)).toBe('one\nTWO\nthree\n')
  })

  it('reads the folder it is given, whatever repository the environment names', async () => {
    const expected = await snapshotTree(dir)
    process.env.GIT_DIR = join(tmpdir(), 'no-such-repository')
    process.env.GIT_INDEX_FILE = join(tmpdir(), 'no-such-index')
    try {
      expect(await snapshotTree(dir)).toBe(expected)
    } finally {
      delete process.env.GIT_DIR
      delete process.env.GIT_INDEX_FILE
    }
  })

  it('is null in a folder that is not in a git repository', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      expect(await snapshotTree(plain)).toBeNull()
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('is refused for a folder that is not there', async () => {
    await expect(snapshotTree(join(dir, 'nope'))).rejects.toMatchObject({ code: 'not_found' })
  })

  it('works in a repository that has no commit yet', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    try {
      execFileSync('git', ['init', '-q'], { cwd: fresh })
      await writeFile(join(fresh, 'x.txt'), 'x\n')
      expect(await snapshotTree(fresh)).toMatch(/^[0-9a-f]{40}$/)
    } finally {
      await rm(fresh, { recursive: true, force: true })
    }
  })
})

describe('changesSince', () => {
  it('holds the diff of a changed file and nothing else', async () => {
    const before = (await snapshotTree(dir))!
    await put('a.txt', 'one\nTWO\nthree\n')
    const changes = await changesSince(dir, before)
    expect(changes.repository).toBe(true)
    expect(changes.patch).toContain('diff --git a/a.txt b/a.txt')
    expect(changes.patch).toContain('-two')
    expect(changes.patch).toContain('+TWO')
    expect(changes.added).toEqual([])
  })

  it('is empty when nothing changed', async () => {
    const before = (await snapshotTree(dir))!
    expect(await changesSince(dir, before)).toEqual({
      repository: true,
      patch: '',
      added: [],
      head: branch(),
    })
  })

  it('lists a new file by its path and number of lines, and keeps its content out of the patch', async () => {
    const before = (await snapshotTree(dir))!
    await put('src/new.txt', 'a\nb\nc\nd\n')
    const changes = await changesSince(dir, before)
    expect(changes.added).toEqual([{ path: 'src/new.txt', lines: 4 }])
    expect(changes.patch).not.toContain('new.txt')
  })

  it('gives a new file its whole content when it is asked for by its path', async () => {
    const before = (await snapshotTree(dir))!
    await put('new.txt', 'hello\nworld\n')
    const one = await changesSince(dir, before, 'new.txt')
    expect(one.patch).toContain('new file mode')
    expect(one.patch).toContain('+hello')
    expect(one.patch).toContain('+world')
    expect(one.added).toEqual([])
  })

  it('has no number of lines for a new binary file', async () => {
    const before = (await snapshotTree(dir))!
    await writeFile(join(dir, 'blob.bin'), Buffer.from([0, 1, 2, 0, 255, 0]))
    expect((await changesSince(dir, before)).added).toEqual([{ path: 'blob.bin', lines: null }])
  })

  it('holds a deleted file in the patch and a rename as one file', async () => {
    await put('big.txt', Array.from({ length: 30 }, (_, i) => `line ${i}`).join('\n') + '\n')
    git('add', '-A')
    git('commit', '-q', '-m', 'second')
    const before = (await snapshotTree(dir))!
    await rm(join(dir, 'gone.txt'))
    await rm(join(dir, 'big.txt'))
    await put('moved.txt', Array.from({ length: 30 }, (_, i) => `line ${i}`).join('\n') + '\n')
    const changes = await changesSince(dir, before)
    expect(changes.patch).toContain('deleted file mode')
    expect(changes.patch).toContain('rename from big.txt')
    expect(changes.patch).toContain('rename to moved.txt')
    expect(changes.added).toEqual([])
  })

  it('does not show what was already changed when the snapshot was taken', async () => {
    await put('a.txt', 'dirty before the agent\n')
    await put('untracked.txt', 'was here\n')
    const before = (await snapshotTree(dir))!
    await put('a.txt', 'dirty before the agent\nand then the agent\n')
    const changes = await changesSince(dir, before)
    expect(changes.patch).toContain('+and then the agent')
    expect(changes.patch).not.toContain('-three')
    expect(changes.added).toEqual([])
  })

  it('never shows an ignored file', async () => {
    const before = (await snapshotTree(dir))!
    await put('ignored.log', 'noise\n')
    expect(await changesSince(dir, before)).toEqual({
      repository: true,
      patch: '',
      added: [],
      head: branch(),
    })
  })

  it('says there is no repository for a folder that is not in one', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      const before = (await snapshotTree(dir))!
      expect(await changesSince(plain, before)).toEqual({
        repository: false,
        patch: '',
        added: [],
        head: null,
      })
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('refuses a snapshot that is not in the repository, and a path that holds a NUL', async () => {
    await put('a.txt', 'changed\n')
    await expect(changesSince(dir, 'a'.repeat(40))).rejects.toMatchObject({ code: 'not_found' })
    const before = (await snapshotTree(dir))!
    await put('a.txt', 'changed again\n')
    await expect(changesSince(dir, before, 'a\0b')).rejects.toMatchObject({ code: 'bad_request' })
  })

  it('takes a path as a name and not as an option or a pattern', async () => {
    const before = (await snapshotTree(dir))!
    await put('a.txt', 'changed\n')
    expect((await changesSince(dir, before, '--stat')).patch).toBe('')
    expect((await changesSince(dir, before, '*.txt')).patch).toBe('')
    expect((await changesSince(dir, before, 'a.txt')).patch).toContain('+changed')
    await expect(stat(join(dir, 'a.txt'))).resolves.toBeDefined()
  })
})

describe('changesSince between two snapshots', () => {
  it('shows what changed from one to the other, whatever the working tree is now', async () => {
    const before = (await snapshotTree(dir))!
    await put('a.txt', 'one\nTWO\nthree\n')
    await put('new.txt', 'x\ny\n')
    const after = (await snapshotTree(dir))!
    await put('a.txt', 'changed again\n')
    await put('later.txt', 'later\n')
    const changes = await changesSince(dir, before, undefined, after)
    expect(changes.repository).toBe(true)
    expect(changes.patch).toContain('+TWO')
    expect(changes.patch).not.toContain('changed again')
    expect(changes.added).toEqual([{ path: 'new.txt', lines: 2 }])
    expect((await changesSince(dir, before, 'new.txt', after)).patch).toContain('+x')
    expect(await snapshotTree(dir)).not.toBe(after)
  })

  it('refuses an after snapshot that is not in the repository', async () => {
    const before = (await snapshotTree(dir))!
    await expect(changesSince(dir, before, undefined, 'b'.repeat(40))).rejects.toMatchObject({
      code: 'not_found',
    })
  })
})

describe('pinSnapshot and unpinSnapshot', () => {
  const ref = 'desktop/exec-1/key-1/start'

  it('keep a snapshot through git gc under refs/synapse, which is not a branch or a tag', async () => {
    await put('pinned.txt', 'only in the snapshot\n')
    const tree = (await snapshotTree(dir))!
    await rm(join(dir, 'pinned.txt'))
    await pinSnapshot(dir, ref, tree)
    expect(git('rev-parse', `refs/synapse/${ref}`).trim()).toBe(tree)
    git('gc', '-q', '--prune=now')
    expect(() => git('cat-file', '-e', tree)).not.toThrow()
    expect(git('branch', '--list').trim()).toBe(`* ${branch()}`)
    expect(git('tag').trim()).toBe('')
  })

  it('removes the ref, and unpinning twice is not an error', async () => {
    const tree = (await snapshotTree(dir))!
    await pinSnapshot(dir, ref, tree)
    await unpinSnapshot(dir, ref)
    expect(git('for-each-ref', 'refs/synapse/').trim()).toBe('')
    await expect(unpinSnapshot(dir, ref)).resolves.toBeUndefined()
  })

  it('refuses a ref that is not one of the app’s, and a tree that is not in the repository', async () => {
    const tree = (await snapshotTree(dir))!
    await expect(pinSnapshot(dir, 'heads/main', tree)).rejects.toMatchObject({
      code: 'bad_request',
    })
    await expect(unpinSnapshot(dir, 'desktop/exec-1/../start')).rejects.toMatchObject({
      code: 'bad_request',
    })
    await expect(pinSnapshot(dir, ref, 'c'.repeat(40))).rejects.toMatchObject({
      code: 'not_found',
    })
  })

  it('leave the refs of the run itself unchanged from a linked worktree, and refuse its names', async () => {
    const tree = (await snapshotTree(dir))!
    git('update-ref', 'refs/synapse/runs/exec-1/start', tree)
    git('update-ref', 'refs/synapse/runs/exec-1/end', tree)
    const runRefs = () =>
      git('for-each-ref', '--format=%(refname) %(objectname)', 'refs/synapse/runs/')
    const before = runRefs()
    const parent = await mkdtemp(join(tmpdir(), 'synapse-worktree-'))
    try {
      const linked = join(parent, 'linked')
      git('worktree', 'add', '-q', '--detach', linked)
      await writeFile(join(linked, 'a.txt'), 'changed in the worktree\n')
      const other = (await snapshotTree(linked))!
      expect(other).not.toBe(tree)
      for (const end of ['start', 'end']) {
        const own = `desktop/exec-1/key-1/${end}`
        await pinSnapshot(linked, own, other)
        expect(git('rev-parse', `refs/synapse/${own}`).trim()).toBe(other)
        await unpinSnapshot(linked, own)
        await expect(pinSnapshot(linked, `runs/exec-1/${end}`, other)).rejects.toMatchObject({
          code: 'bad_request',
        })
        await expect(unpinSnapshot(linked, `runs/exec-1/${end}`)).rejects.toMatchObject({
          code: 'bad_request',
        })
      }
      expect(runRefs()).toBe(before)
      expect(git('for-each-ref', 'refs/synapse/desktop/').trim()).toBe('')
    } finally {
      await rm(parent, { recursive: true, force: true })
    }
  })

  it('refuses a folder inside a repository that is not its root, and pins nothing', async () => {
    await put('sub/file.txt', 'in a folder\n')
    const tree = (await snapshotTree(dir))!
    await expect(pinSnapshot(join(dir, 'sub'), ref, tree)).rejects.toMatchObject({
      code: 'bad_request',
      message: 'the folder is not the root of a git repository',
    })
    expect(git('for-each-ref', 'refs/synapse/').trim()).toBe('')
  })
})

describe('headTree', () => {
  it('is the tree of the last commit, and changes against it are everything not committed', async () => {
    expect(await headTree(dir)).toBe(git('rev-parse', 'HEAD^{tree}').trim())
    await put('a.txt', 'one\nTWO\nthree\n')
    await put('src/new.txt', 'fresh\n')
    const changes = await changesSince(dir, (await headTree(dir))!)
    expect(changes.patch).toContain('+TWO')
    expect(changes.added).toEqual([{ path: 'src/new.txt', lines: 1 }])
  })

  it('is the empty tree in a repository with no commit, so that every file is new', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    try {
      execFileSync('git', ['init', '-q'], { cwd: fresh })
      await writeFile(join(fresh, 'x.txt'), 'x\n')
      const empty = await headTree(fresh)
      expect(empty).toMatch(/^[0-9a-f]{40}$/)
      expect(await changesSince(fresh, empty!)).toMatchObject({
        repository: true,
        added: [{ path: 'x.txt', lines: 1 }],
      })
    } finally {
      await rm(fresh, { recursive: true, force: true })
    }
  })

  it('is null outside a repository, and refused for a folder that is not there', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      expect(await headTree(plain)).toBeNull()
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
    await expect(headTree(join(dir, 'nope'))).rejects.toMatchObject({ code: 'not_found' })
  })
})

describe('headPosition', () => {
  it('is the branch checked out, and follows a switch', async () => {
    expect(await headPosition(dir)).toBe(branch())
    git('checkout', '-q', '-b', 'other')
    expect(await headPosition(dir)).toBe('other')
    const changes = await changesSince(dir, (await snapshotTree(dir))!)
    expect(changes.head).toBe('other')
  })

  it('is the commit when HEAD is detached', async () => {
    const commit = git('rev-parse', 'HEAD').trim()
    git('checkout', '-q', '--detach')
    expect(await headPosition(dir)).toBe(commit)
  })

  it('is the branch before its first commit, and null outside a repository', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      execFileSync('git', ['init', '-q', '-b', 'start'], { cwd: fresh })
      expect(await headPosition(fresh)).toBe('start')
      expect(await headPosition(plain)).toBeNull()
    } finally {
      await rm(fresh, { recursive: true, force: true })
      await rm(plain, { recursive: true, force: true })
    }
  })
})

// Commits a change with the message it is given and says its hash.
async function commitOf(message: string, files: Record<string, string>): Promise<string> {
  for (const [name, text] of Object.entries(files)) await put(name, text)
  git('add', '-A')
  git('commit', '-q', '-m', message)
  return git('rev-parse', 'HEAD').trim()
}

// Commits one new file and nothing else that is changed or untracked.
async function commitOfOnly(message: string, name: string, text: string): Promise<void> {
  await put(name, text)
  git('add', '--', name)
  git('commit', '-q', '-m', message)
}

// Names `commit` as what the default branch of the remote `origin` holds, with no remote to fetch
// from.
function setOriginHead(commit: string): void {
  git('update-ref', 'refs/remotes/origin/main', commit)
  git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
}

describe('mergeBase', () => {
  it('is the commit where HEAD meets the default branch of origin', async () => {
    const shared = git('rev-parse', 'HEAD').trim()
    git('checkout', '-q', '-b', 'other')
    const incoming = await commitOf('incoming', { 'in.txt': 'in\n' })
    setOriginHead(incoming)
    git('checkout', '-q', '-')
    await commitOf('own', { 'own.txt': 'own\n' })
    expect(await mergeBase(dir)).toBe(shared)
    git('merge', '-q', '--no-edit', 'other')
    expect(await mergeBase(dir)).toBe(incoming)
  })

  it('is null without origin/HEAD, also with a branch of origin', async () => {
    expect(await mergeBase(dir)).toBeNull()
    git('update-ref', 'refs/remotes/origin/main', 'HEAD')
    expect(await mergeBase(dir)).toBeNull()
  })

  it('is null when the two histories share no commit', async () => {
    const apart = git('commit-tree', '-m', 'apart', 'HEAD^{tree}').trim()
    setOriginHead(apart)
    expect(await mergeBase(dir)).toBeNull()
  })

  it('is null before the first commit, and outside a repository', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      execFileSync('git', ['init', '-q'], { cwd: fresh })
      execFileSync(
        'git',
        ['symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main'],
        { cwd: fresh },
      )
      expect(await mergeBase(fresh)).toBeNull()
      expect(await mergeBase(plain)).toBeNull()
    } finally {
      await rm(fresh, { recursive: true, force: true })
      await rm(plain, { recursive: true, force: true })
    }
  })
})

// More new files than the names of their objects fit in the output the host reads from git.
const MANY_FILES = 110_000
// More files in conflict than a merge names in that output.
const MANY_CONFLICTS = 20_000

// Commits on top of `onto`, as the branch `name`, `count` files that each hold `text` and their
// number, without putting them in the working tree.
function bulkCommit(name: string, onto: string, count: number, text = 'file'): string {
  const lines = [
    `commit refs/heads/${name}`,
    'committer A <a@example.com> 0 +0000',
    'data 4',
    'bulk',
  ]
  lines.push(`from ${git('rev-parse', onto).trim()}`)
  for (let n = 0; n < count; n++) {
    const contents = `${text} ${n}\n`
    lines.push(`M 100644 inline bulk/${n}.txt`, `data ${contents.length}`, contents)
  }
  execFileSync('git', ['fast-import', '--quiet', '--force'], {
    cwd: dir,
    input: `${lines.join('\n')}\n`,
  })
  return git('rev-parse', `refs/heads/${name}`).trim()
}

// A file with room for two edits far enough apart that git merges them.
function longFile(first: string, last: string): string {
  return `${first}\n1\n2\n3\n4\n5\n6\n7\n8\n${last}\n`
}

// Makes a commit on HEAD, which is the default branch of origin, and two commits after it that HEAD
// does not have: `base` is where it stays and `tip` where origin gets to.
async function withIncoming(): Promise<{ base: string; first: string; tip: string }> {
  const base = await commitOf('base', { 'shared.txt': longFile('top', 'bottom') })
  setOriginHead(base)
  const own = branch()
  git('checkout', '-q', '-b', 'upstream')
  const first = await commitOf('incoming one', { 'in.txt': 'in\n' })
  const tip = await commitOf('incoming two', { 'shared.txt': longFile('TOP', 'bottom') })
  git('checkout', '-q', own)
  return { base, first, tip }
}

describe('incomingSnapshot', () => {
  const unchanged = (before: string) => ({ before, from: null, count: 0, commits: [] })

  // A starting snapshot with a file that is not committed yet, and where HEAD then met the default
  // branch.
  async function start(): Promise<{ before: string; since: string }> {
    await put('draft.txt', 'not committed at the start\n')
    return { before: (await snapshotTree(dir))!, since: (await mergeBase(dir))! }
  }

  it.each([
    ['a fast-forward', false, (tip: string) => git('merge', '-q', '--ff-only', tip)],
    ['a merge', true, (tip: string) => git('merge', '-q', '--no-edit', tip)],
    ['a rebase', true, (tip: string) => git('rebase', '-q', tip)],
  ])('leaves only own commits and edits after %s', async (_name, commits, take) => {
    const { base, tip } = await withIncoming()
    const { before, since } = await start()
    expect(since).toBe(base)
    if (commits) await commitOfOnly('own commit', 'committed.txt', 'committed\n')
    setOriginHead(tip)
    take(tip)
    await put('shared.txt', longFile('TOP', 'BOTTOM'))
    await put('own.txt', 'own\n')

    const moved = await incomingSnapshot(dir, before, since)
    expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
    expect(moved.commits.map((c) => c.subject)).toEqual(['incoming two', 'incoming one'])
    const changes = await changesSince(dir, moved.before)
    expect(changes.patch).toContain('-bottom\n+BOTTOM')
    expect(changes.patch).not.toContain('-top')
    expect(changes.added.map((f) => f.path).sort()).toEqual(
      commits ? ['committed.txt', 'own.txt'] : ['own.txt'],
    )
  })

  it('leaves only own edits after a reset to an earlier commit of the default branch', async () => {
    const { base, tip } = await withIncoming()
    git('merge', '-q', '--ff-only', tip)
    setOriginHead(tip)
    const { before, since } = await start()
    expect(since).toBe(tip)
    git('reset', '-q', '--hard', base)
    await put('own.txt', 'own\n')

    const moved = await incomingSnapshot(dir, before, since)
    expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
    expect(moved.commits.map((c) => c.subject)).toEqual(['incoming two', 'incoming one'])
    expect(await changesSince(dir, moved.before)).toMatchObject({
      patch: '',
      added: [{ path: 'own.txt', lines: 1 }],
    })
  })

  // The default branch of origin is force-pushed: its last commit is replaced by one that has the
  // files `files` as given and otherwise what the commit before it holds.
  function rewriteOriginHead(onto: string, files: Record<string, string>): string {
    const index = { GIT_INDEX_FILE: join(dir, '.git', 'rewrite-index') }
    const run = (args: string[], input?: string) =>
      execFileSync('git', args, {
        cwd: dir,
        env: { ...process.env, ...IDENTITY, ...index },
        input,
      })
        .toString()
        .trim()
    run(['read-tree', onto])
    for (const [name, text] of Object.entries(files)) {
      const blob = run(['hash-object', '-w', '--stdin'], text)
      run(['update-index', '--add', '--cacheinfo', `100644,${blob},${name}`])
    }
    const tip = run(['commit-tree', run(['write-tree']), '-p', onto, '-m', 'rewritten'])
    setOriginHead(tip)
    return tip
  }

  // HEAD and the default branch of origin are both at the second incoming commit when the starting
  // snapshot is taken.
  async function startAtTip(): Promise<{
    base: string
    first: string
    tip: string
    before: string
  }> {
    const commits = await withIncoming()
    git('merge', '-q', '--ff-only', commits.tip)
    setOriginHead(commits.tip)
    return { ...commits, before: (await snapshotTree(dir))! }
  }

  it('moves nothing when the default branch is rewritten and HEAD stays', async () => {
    const { first, tip, before } = await startAtTip()
    rewriteOriginHead(first, { 'other.txt': 'other\n' })
    expect(await mergeBase(dir)).toBe(first)
    expect(await incomingSnapshot(dir, before, tip)).toEqual(unchanged(before))
    // A run that ended: the merge base and the tree taken at its end.
    const after = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, tip, first, after)).toEqual(unchanged(before))
  })

  it('moves nothing when the default branch goes back and HEAD stays, with own work', async () => {
    const { base, tip, before } = await startAtTip()
    setOriginHead(base)
    await commitOf('own commit', { 'committed.txt': 'committed\n' })
    await put('shared.txt', longFile('TOP', 'BOTTOM'))
    expect(await incomingSnapshot(dir, before, tip)).toEqual(unchanged(before))
    const after = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, tip, base, after)).toEqual(unchanged(before))
  })

  it('moves a snapshot back after a reset that a run ended with, wherever HEAD is later', async () => {
    const { base, tip, before } = await startAtTip()
    git('reset', '-q', '--hard', base)
    await put('own.txt', 'own\n')
    const after = (await snapshotTree(dir))!
    git('stash', '-q', '--include-untracked')
    git('merge', '-q', '--ff-only', tip)
    const moved = await incomingSnapshot(dir, before, tip, base, after)
    expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
    expect(await changesSince(dir, moved.before, undefined, after)).toMatchObject({
      patch: '',
      added: [{ path: 'own.txt', lines: 1 }],
    })
  })

  // Whether a run's end held the commits cannot be told when its own edits are on their lines.
  it('moves nothing when the end of a run changed the lines of the commits it went back over', async () => {
    const { base, tip, before } = await startAtTip()
    setOriginHead(base)
    await put('shared.txt', longFile('mine', 'bottom'))
    const after = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, tip, base, after)).toEqual(unchanged(before))
  })

  it('moves a snapshot back only over the commits HEAD let go of', async () => {
    const { base, first, tip, before } = await startAtTip()
    setOriginHead(base)
    git('reset', '-q', '--hard', first)
    const moved = await incomingSnapshot(dir, before, tip)
    expect(moved).toMatchObject({ from: 'origin/main', count: 1 })
    expect(moved.commits.map((c) => c.subject)).toEqual(['incoming two'])
    expect(await changesSince(dir, moved.before)).toMatchObject({ patch: '', added: [] })
  })

  it('takes in a rewritten default branch that HEAD merged, and keeps what HEAD held', async () => {
    const { first, tip, before } = await startAtTip()
    const rewritten = rewriteOriginHead(first, { 'other.txt': 'other\n' })
    git('merge', '-q', '--no-edit', rewritten)
    const after = (await snapshotTree(dir))!
    for (const [until, compared] of [
      [undefined, undefined],
      [rewritten, after],
    ] as const) {
      const moved = await incomingSnapshot(dir, before, tip, until, compared)
      expect(moved).toMatchObject({ from: 'origin/main', count: 1 })
      expect(moved.commits.map((c) => c.subject)).toEqual(['rewritten'])
      expect(await changesSince(dir, moved.before)).toMatchObject({ patch: '', added: [] })
    }
  })

  it('moves a snapshot onto a rewritten default branch that HEAD went over to', async () => {
    const { first, tip, before } = await startAtTip()
    const rewritten = rewriteOriginHead(first, { 'other.txt': 'other\n' })
    git('reset', '-q', '--hard', rewritten)
    const after = (await snapshotTree(dir))!
    for (const [until, compared] of [
      [undefined, undefined],
      [rewritten, after],
    ] as const) {
      const moved = await incomingSnapshot(dir, before, tip, until, compared)
      expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
      expect(await changesSince(dir, moved.before)).toMatchObject({ patch: '', added: [] })
    }
  })

  // The rewritten commit changes the line that the commit it replaces changed, in another way.
  const sameLines = { 'shared.txt': longFile('Top', 'bottom') }

  it('moves a snapshot onto a rewrite of the same lines that HEAD went over to', async () => {
    const { first, tip, before } = await startAtTip()
    const rewritten = rewriteOriginHead(first, sameLines)
    git('reset', '-q', '--hard', rewritten)
    await put('own.txt', 'own\n')
    const after = (await snapshotTree(dir))!
    for (const [until, compared] of [
      [undefined, undefined],
      [rewritten, after],
    ] as const) {
      const moved = await incomingSnapshot(dir, before, tip, until, compared)
      expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
      expect(await changesSince(dir, moved.before, undefined, compared)).toMatchObject({
        patch: '',
        added: [{ path: 'own.txt', lines: 1 }],
      })
    }
  })

  it('moves nothing when the end of a run has the rewritten lines in a third way', async () => {
    const { first, tip, before } = await startAtTip()
    const rewritten = rewriteOriginHead(first, sameLines)
    git('reset', '-q', '--hard', rewritten)
    await put('shared.txt', longFile('mine', 'bottom'))
    const after = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, tip, rewritten, after)).toEqual(unchanged(before))
  })

  it('moves a snapshot over more new files than git can name in what the host reads', async () => {
    const base = git('rev-parse', 'HEAD').trim()
    const before = (await snapshotTree(dir))!
    const tip = bulkCommit('upstream', base, MANY_FILES)
    setOriginHead(tip)
    const moved = await incomingSnapshot(dir, before, base, tip)
    expect(moved).toMatchObject({ from: 'origin/main', count: 1 })
    expect(moved.before).toBe(git('rev-parse', `${tip}^{tree}`).trim())
  }, 60_000)

  it('is the snapshot unchanged when the conflicts are too many to read', async () => {
    const base = bulkCommit('upstream', 'HEAD', MANY_CONFLICTS)
    setOriginHead(base)
    const tip = bulkCommit('upstream', base, MANY_CONFLICTS, 'theirs')
    const own = bulkCommit('own', base, MANY_CONFLICTS, 'mine')
    const before = git('rev-parse', `${own}^{tree}`).trim()
    expect(await incomingSnapshot(dir, before, base, tip)).toEqual(unchanged(before))
  }, 60_000)

  describe('in a clone without file contents', () => {
    let clone: string

    // Git in the clone, which is left with the folder `dir` as its remote.
    function inClone(...args: string[]): string {
      return execFileSync('git', args, {
        cwd: clone,
        env: { ...process.env, ...IDENTITY },
      }).toString()
    }

    // A clone made when the default branch of origin was at `base`; origin then gets a commit that
    // changes `x.txt` and adds a file, and a branch `feature` that changes `x.txt` once more.
    async function cloned(): Promise<{ base: string; incoming: string }> {
      git('config', 'uploadpack.allowfilter', 'true')
      git('config', 'uploadpack.allowanysha1inwant', 'true')
      git('checkout', '-q', '-B', 'main')
      const base = await commitOf('base', { 'x.txt': 'x one\n' })
      execFileSync('git', ['clone', '-q', '--filter=blob:none', pathToFileURL(dir).href, clone])
      const incoming = await commitOf('incoming one', { 'x.txt': 'x two\n', 'y.txt': 'y\n' })
      git('checkout', '-q', '-b', 'feature')
      await commitOf('on the feature', { 'x.txt': 'x three\n' })
      git('checkout', '-q', 'main')
      return { base, incoming }
    }

    // The contents of `x.txt` as the incoming commit left it, which a checkout of `feature` never
    // needs; whether the clone holds them.
    function holdsContents(commit: string): boolean {
      const blob = git('rev-parse', `${commit}:x.txt`).trim()
      const listed = inClone('rev-list', '--objects', '--missing=print', '--all')
      return !listed.includes(`?${blob}`)
    }

    function cutOff(): void {
      inClone('remote', 'set-url', 'origin', pathToFileURL(join(clone, 'nowhere')).href)
    }

    beforeEach(async () => {
      clone = await mkdtemp(join(tmpdir(), 'synapse-partial-'))
    })

    afterEach(async () => {
      await rm(clone, { recursive: true, force: true })
    })

    it('lists the incoming commits with the remote out of reach', async () => {
      await cloned()
      await commitOf('incoming two', { 'x.txt': 'x four\n' })
      const before = (await snapshotTree(clone))!
      const since = (await mergeBase(clone))!
      inClone('fetch', '-q')
      inClone('merge', '-q', '--ff-only', 'origin/main')
      cutOff()
      const moved = await incomingSnapshot(clone, before, since)
      expect(moved).toMatchObject({ from: 'origin/main', count: 2 })
      expect(moved.commits.map((c) => c.subject)).toEqual(['incoming two', 'incoming one'])
      expect(await changesSince(clone, moved.before)).toMatchObject({ patch: '', added: [] })
    })

    it('moves nothing when the moved snapshot would need contents the clone lacks', async () => {
      const { incoming } = await cloned()
      const before = (await snapshotTree(clone))!
      const since = (await mergeBase(clone))!
      inClone('fetch', '-q')
      inClone('merge', '-q', '--ff-only', 'origin/feature')
      cutOff()
      expect(holdsContents(incoming)).toBe(false)
      expect(await incomingSnapshot(clone, before, since)).toEqual(unchanged(before))
      expect((await changesSince(clone, before)).patch).toContain('+x three')
    })

    it('moves nothing when the contents it lacks are too many to list', async () => {
      await cloned()
      const before = (await snapshotTree(clone))!
      const since = (await mergeBase(clone))!
      const tip = bulkCommit('main', 'main', MANY_FILES)
      inClone('fetch', '-q')
      cutOff()
      expect(await incomingSnapshot(clone, before, since, tip)).toEqual(unchanged(before))
    }, 60_000)

    it('fetches nothing from the remote to merge', async () => {
      const { incoming } = await cloned()
      const since = (await mergeBase(clone))!
      // A starting snapshot with its own edit of the file, so that merging it reads the contents.
      await writeFile(join(clone, 'x.txt'), 'x mine\n')
      const before = (await snapshotTree(clone))!
      inClone('checkout', '-q', '--', 'x.txt')
      inClone('fetch', '-q')
      inClone('merge', '-q', '--ff-only', 'origin/feature')
      expect(await incomingSnapshot(clone, before, since)).toEqual(unchanged(before))
      expect(holdsContents(incoming)).toBe(false)
    })

    it('fetches no tree from the remote to make the commits of a merge', async () => {
      git('config', 'uploadpack.allowfilter', 'true')
      git('config', 'uploadpack.allowanysha1inwant', 'true')
      git('checkout', '-q', '-B', 'main')
      await commitOf('base', { 'x.txt': 'x\n' })
      git('checkout', '-q', '-b', 'feature')
      await commitOf('on the feature', { 'f.txt': 'f\n' })
      git('checkout', '-q', 'main')
      await commitOf('incoming', { 'y.txt': 'y\n' })
      // A clone without trees holds those of what it has checked out, so not the fork point's.
      const url = pathToFileURL(dir).href
      execFileSync('git', ['clone', '-q', '--filter=tree:0', '--branch', 'feature', url, clone])
      const before = (await snapshotTree(clone))!
      const since = (await mergeBase(clone))!
      inClone('reset', '-q', '--hard', 'origin/main')
      // What is fetched from the remote arrives as a pack.
      const packs = () => readdir(join(clone, '.git', 'objects', 'pack'))
      const held = await packs()
      expect(await incomingSnapshot(clone, before, since)).toEqual(unchanged(before))
      expect(await packs()).toEqual(held)
    })
  })

  it('says who made each incoming commit and when, and counts no lines', async () => {
    const { base, tip } = await withIncoming()
    const { commits } = await incomingSnapshot(dir, (await snapshotTree(dir))!, base, tip)
    expect(commits[0]).toMatchObject({ hash: tip, author: 'A', added: 0, removed: 0 })
    expect(Number.isNaN(Date.parse(commits[0]?.time ?? ''))).toBe(false)
  })

  it('counts and lists the commits a merge brought into the default branch', async () => {
    const base = git('rev-parse', 'HEAD').trim()
    setOriginHead(base)
    const own = branch()
    git('checkout', '-q', '-b', 'feature')
    await commitOf('on the feature', { 'f.txt': 'f\n' })
    git('checkout', '-q', '-b', 'upstream', base)
    git('merge', '-q', '--no-ff', '-m', 'merge the feature', 'feature')
    const tip = git('rev-parse', 'HEAD').trim()
    git('checkout', '-q', own)
    const moved = await incomingSnapshot(dir, (await snapshotTree(dir))!, base, tip)
    expect(moved.count).toBe(2)
    expect(moved.commits.map((c) => c.subject)).toEqual(['merge the feature', 'on the feature'])
  })

  it('lists at most 200 commits and counts them all', async () => {
    const base = git('rev-parse', 'HEAD').trim()
    let tip = base
    for (let n = 1; n <= 201; n++) {
      tip = git('commit-tree', '-p', tip, '-m', `incoming ${n}`, 'HEAD^{tree}').trim()
    }
    setOriginHead(tip)
    const moved = await incomingSnapshot(dir, (await snapshotTree(dir))!, base, tip)
    expect(moved.count).toBe(201)
    expect(moved.commits).toHaveLength(200)
    expect(moved.commits[0]?.subject).toBe('incoming 201')
    expect(moved.commits[199]?.subject).toBe('incoming 2')
  }, 30_000)

  it('moves only up to until when the default branch has moved on', async () => {
    const { base, first, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    setOriginHead(tip)
    git('merge', '-q', '--ff-only', tip)
    const moved = await incomingSnapshot(dir, before, base, first)
    expect(moved.count).toBe(1)
    expect(moved.commits.map((c) => c.subject)).toEqual(['incoming one'])
    const changes = await changesSince(dir, moved.before)
    expect(changes.added).toEqual([])
    expect(changes.patch).toContain('-top\n+TOP')
  })

  it('keeps an own commit that is not on the default branch', async () => {
    const { base, tip } = await withIncoming()
    setOriginHead(tip)
    const before = (await snapshotTree(dir))!
    await commitOf('own commit', { 'committed.txt': 'committed\n' })
    expect(await incomingSnapshot(dir, before, base)).toEqual(unchanged(before))
  })

  it('is the snapshot unchanged when since and until are the same commit', async () => {
    const { base } = await withIncoming()
    const before = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, base, base)).toEqual(unchanged(before))
    expect(await incomingSnapshot(dir, before, base.slice(0, 12), base)).toEqual(unchanged(before))
  })

  it('is the snapshot unchanged when the merge conflicts', async () => {
    const { base, tip } = await withIncoming()
    await put('shared.txt', longFile('mine', 'bottom'))
    const before = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, base, tip)).toEqual(unchanged(before))
  })

  it('is the snapshot unchanged when the merge fails, as with a snapshot that is gone', async () => {
    const { base, tip } = await withIncoming()
    const gone = 'a'.repeat(40)
    expect(await incomingSnapshot(dir, gone, base, tip)).toEqual(unchanged(gone))
  })

  it('is the snapshot unchanged when a commit is missing', async () => {
    const { base, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    const gone = 'a'.repeat(40)
    expect(await incomingSnapshot(dir, before, gone, tip)).toEqual(unchanged(before))
    expect(await incomingSnapshot(dir, before, base, gone)).toEqual(unchanged(before))
    // A tree is not a commit.
    expect(await incomingSnapshot(dir, before, before, tip)).toEqual(unchanged(before))
  })

  it('is the snapshot unchanged without origin/HEAD, also with a branch of origin', async () => {
    const { base, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    git('update-ref', 'refs/remotes/origin/main', tip)
    git('symbolic-ref', '--delete', 'refs/remotes/origin/HEAD')
    expect(await incomingSnapshot(dir, before, base, tip)).toEqual(unchanged(before))
    expect(await incomingSnapshot(dir, before, base)).toEqual(unchanged(before))
  })

  it('is the snapshot unchanged when HEAD and the default branch share no commit', async () => {
    const base = git('rev-parse', 'HEAD').trim()
    setOriginHead(git('commit-tree', '-m', 'apart', 'HEAD^{tree}').trim())
    const before = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, base)).toEqual(unchanged(before))
  })

  it('leaves the refs, the index and the working tree as they were', async () => {
    const { base, tip } = await withIncoming()
    await put('draft.txt', 'not committed\n')
    const before = (await snapshotTree(dir))!
    setOriginHead(tip)
    const state = async () => ({
      index: (await readFile(join(dir, '.git', 'index'))).toString('base64'),
      refs: git('for-each-ref'),
      head: git('symbolic-ref', 'HEAD'),
      shared: await readFile(join(dir, 'shared.txt'), 'utf8'),
      draft: await readFile(join(dir, 'draft.txt'), 'utf8'),
    })
    const status = git('status', '--porcelain=v1')
    const was = await state()
    const moved = await incomingSnapshot(dir, before, base, tip)
    expect(moved.before).not.toBe(before)
    expect(await state()).toEqual(was)
    await put('shared.txt', longFile('mine', 'bottom'))
    const conflicting = (await snapshotTree(dir))!
    const dirty = await state()
    expect((await incomingSnapshot(dir, conflicting, base, tip)).count).toBe(0)
    expect(await state()).toEqual(dirty)
    await put('shared.txt', was.shared)
    expect(git('status', '--porcelain=v1')).toBe(status)
  })

  // The driver leaves the file `driver-ran` where git runs it, and settles the file as it was.
  const DRIVER = 'echo ran >> driver-ran'

  it.each([
    [
      'in the repository, named by .gitattributes',
      async () => {
        await put('.gitattributes', 'shared.txt merge=probe\n')
        git('config', 'merge.probe.driver', DRIVER)
        return () => git('config', '--unset', 'merge.probe.driver')
      },
    ],
    [
      'in an included file, as the default',
      async () => {
        await put(
          '.git/drivers',
          `[merge]\n\tdefault = probe\n[merge "probe"]\n\tdriver = ${DRIVER}\n`,
        )
        git('config', 'include.path', 'drivers')
        return () => git('config', '--unset', 'include.path')
      },
    ],
  ])('runs no merge driver and moves nothing with one %s', async (_name, configure) => {
    const { base, tip } = await withIncoming()
    await put('shared.txt', longFile('top', 'BOTTOM'))
    const remove = await configure()
    const before = (await snapshotTree(dir))!
    expect(await incomingSnapshot(dir, before, base, tip)).toEqual(unchanged(before))
    await expect(stat(join(dir, 'driver-ran'))).rejects.toMatchObject({ code: 'ENOENT' })
    remove()
    expect((await incomingSnapshot(dir, before, base, tip)).count).toBe(2)
  })

  it('looks for a merge driver in the same configuration the merge reads', async () => {
    const { base, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    git('config', 'merge.probe.driver', DRIVER)
    await put('.git/other', '')
    vi.stubEnv('GIT_CONFIG', join(dir, '.git', 'other'))
    try {
      expect(await incomingSnapshot(dir, before, base, tip)).toEqual(unchanged(before))
    } finally {
      vi.unstubAllEnvs()
    }
  })

  // The filter leaves the file `filter-ran` where git runs it, and passes the contents through.
  const FILTER = 'echo ran >> filter-ran; cat'

  it('runs no content filter where git is set to renormalize merges', async () => {
    const { base, tip } = await withIncoming()
    await put('shared.txt', longFile('top', 'BOTTOM'))
    await put('.gitattributes', 'shared.txt filter=probe\n')
    git('config', 'filter.probe.clean', FILTER)
    git('config', 'filter.probe.smudge', FILTER)
    git('config', 'merge.renormalize', 'true')
    const before = (await snapshotTree(dir))!
    // Taking the snapshot runs the clean filter.
    await rm(join(dir, 'filter-ran'))
    expect((await incomingSnapshot(dir, before, base, tip)).count).toBe(2)
    await expect(stat(join(dir, 'filter-ran'))).rejects.toMatchObject({ code: 'ENOENT' })
  })

  it('moves a snapshot in a repository that gives git no identity', async () => {
    const { base, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    git('config', 'user.name', '')
    git('config', 'user.useConfigOnly', 'true')
    expect((await incomingSnapshot(dir, before, base, tip)).count).toBe(2)
  })

  it('writes no new object when the same snapshot is moved again later', async () => {
    const { base, tip } = await withIncoming()
    const before = (await snapshotTree(dir))!
    const moved = await incomingSnapshot(dir, before, base, tip)
    const objects = git('count-objects', '-v')
    // A commit says its time to the second.
    await new Promise((resolve) => setTimeout(resolve, 1100))
    expect(await incomingSnapshot(dir, before, base, tip)).toEqual(moved)
    expect(git('count-objects', '-v')).toBe(objects)
  })

  it('is the snapshot unchanged outside a repository, and refused for a folder that is not there', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    const tree = 'a'.repeat(40)
    try {
      expect(await incomingSnapshot(plain, tree, 'abcdef0')).toEqual(unchanged(tree))
      await expect(incomingSnapshot(join(plain, 'nope'), tree, 'abcdef0')).rejects.toMatchObject({
        code: 'not_found',
      })
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('refuses a since or an until that is not a commit hash', async () => {
    const before = (await snapshotTree(dir))!
    await expect(incomingSnapshot(dir, before, 'HEAD')).rejects.toMatchObject({
      code: 'bad_request',
    })
    await expect(incomingSnapshot(dir, before, 'abcdef0', '--all')).rejects.toMatchObject({
      code: 'bad_request',
    })
  })
})

describe('commitLog', () => {
  it('lists the commits of HEAD newest first, with who made them and when', async () => {
    await commitOf('second', { 'b.txt': 'b\n' })
    await commitOf('third', { 'c.txt': 'c\n' })
    const log = await commitLog(dir, 10)
    expect(log.repository).toBe(true)
    expect(log.more).toBe(false)
    expect(log.commits.map((c) => c.subject)).toEqual(['third', 'second', 'first'])
    expect(log.commits[0]?.hash).toBe(git('rev-parse', 'HEAD').trim())
    expect(log.commits[0]?.author).toBe('A')
    expect(Number.isNaN(Date.parse(log.commits[0]?.time ?? ''))).toBe(false)
  })

  it('counts the lines each commit added and removed, a merge against its first parent', async () => {
    await commitOf('add a line', { 'b.txt': 'b\n' })
    await commitOf('change a line', { 'a.txt': 'one\nTWO\nthree\n' })
    const main = branch()
    git('checkout', '-q', '-b', 'side')
    await commitOf('on side', { 's.txt': 's1\ns2\n' })
    git('checkout', '-q', main)
    git('merge', '-q', '--no-ff', '-m', 'merge side', 'side')
    const log = await commitLog(dir, 10)
    const counts = log.commits.map((c) => [c.subject, c.added, c.removed])
    expect(counts).toEqual([
      ['merge side', 2, 0],
      ['change a line', 1, 1],
      ['add a line', 1, 0],
      ['first', 5, 0],
    ])
  })

  it('gives a page at a time, from the one after the last already listed', async () => {
    await commitOf('second', { 'b.txt': 'b\n' })
    await commitOf('third', { 'c.txt': 'c\n' })
    const first = await commitLog(dir, 2)
    expect(first.commits.map((c) => c.subject)).toEqual(['third', 'second'])
    expect(first.more).toBe(true)
    const next = await commitLog(dir, 2, first.commits[1]?.hash)
    expect(next.commits.map((c) => c.subject)).toEqual(['first'])
    expect(next.more).toBe(false)
  })

  it('follows the first parent, so a merge is one commit and what it brought in is not listed', async () => {
    const main = branch()
    git('checkout', '-q', '-b', 'side')
    await commitOf('on side', { 's.txt': 's\n' })
    git('checkout', '-q', main)
    git('merge', '-q', '--no-ff', '-m', 'merge side', 'side')
    const log = await commitLog(dir, 10)
    expect(log.commits.map((c) => c.subject)).toEqual(['merge side', 'first'])
  })

  it('keeps a subject with a tab, and gives a subject of two lines as one', async () => {
    await commitOf('a\tb', { 'b.txt': 'b\n' })
    await commitOf('line one\nline two', { 'c.txt': 'c\n' })
    const log = await commitLog(dir, 10)
    expect(log.commits.map((c) => c.subject)).toEqual(['line one line two', 'a\tb', 'first'])
  })

  it('has no commits before the first, and no repository outside one', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      execFileSync('git', ['init', '-q'], { cwd: fresh })
      expect(await commitLog(fresh, 10)).toEqual({ repository: true, commits: [], more: false })
      expect(await commitLog(plain, 10)).toEqual({ repository: false, commits: [], more: false })
    } finally {
      await rm(fresh, { recursive: true, force: true })
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('refuses a cursor that is not a hash, and one that is not in the repository', async () => {
    await expect(commitLog(dir, 10, '--all')).rejects.toMatchObject({ code: 'bad_request' })
    await expect(commitLog(dir, 10, 'HEAD')).rejects.toMatchObject({ code: 'bad_request' })
    await expect(commitLog(dir, 10, 'abcdef0')).rejects.toMatchObject({ code: 'not_found' })
  })
})

describe('commitChanges', () => {
  it('is what a commit changed against its parent: a changed file in the patch, a new one listed', async () => {
    const hash = await commitOf('change', { 'a.txt': 'one\nTWO\nthree\n', 'src/new.txt': 'x\ny\n' })
    const changes = await commitChanges(dir, hash)
    expect(changes.repository).toBe(true)
    expect(changes.patch).toContain('-two')
    expect(changes.patch).toContain('+TWO')
    expect(changes.patch).not.toContain('src/new.txt')
    expect(changes.added).toEqual([{ path: 'src/new.txt', lines: 2 }])
    expect(changes.head).toBe(branch())
  })

  it('compares the first commit with nothing, so every file of it is new', async () => {
    const first = git('rev-list', '--max-parents=0', 'HEAD').trim()
    const changes = await commitChanges(dir, first)
    expect(changes.added.map((f) => f.path).sort()).toEqual(['.gitignore', 'a.txt', 'gone.txt'])
  })

  it('gives one file whole when asked for by its path, and a rename as one file', async () => {
    const added = await commitOf('add', { 'src/new.txt': 'x\ny\n' })
    expect((await commitChanges(dir, added, 'src/new.txt')).patch).toContain('+y')
    git('mv', 'gone.txt', 'kept.txt')
    git('commit', '-q', '-m', 'rename')
    const renamed = await commitChanges(dir, git('rev-parse', 'HEAD').trim())
    expect(renamed.patch).toContain('rename from gone.txt')
    expect(renamed.patch).toContain('rename to kept.txt')
  })

  it('shows a merge against the branch it was merged into', async () => {
    const main = branch()
    git('checkout', '-q', '-b', 'side')
    await commitOf('on side', { 's.txt': 's\n' })
    git('checkout', '-q', main)
    git('merge', '-q', '--no-ff', '-m', 'merge side', 'side')
    const changes = await commitChanges(dir, git('rev-parse', 'HEAD').trim())
    expect(changes.added).toEqual([{ path: 's.txt', lines: 1 }])
  })

  it('refuses what is not a commit hash, a commit that is not there, and a path with a NUL', async () => {
    await expect(commitChanges(dir, 'HEAD')).rejects.toMatchObject({ code: 'bad_request' })
    await expect(commitChanges(dir, '--stat')).rejects.toMatchObject({ code: 'bad_request' })
    await expect(commitChanges(dir, 'abcdef0')).rejects.toMatchObject({ code: 'not_found' })
    const hash = git('rev-parse', 'HEAD').trim()
    await expect(commitChanges(dir, hash, 'a\0b')).rejects.toMatchObject({ code: 'bad_request' })
  })

  it('says there is no repository for a folder outside one', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      expect(await commitChanges(plain, 'abcdef0')).toEqual({
        repository: false,
        patch: '',
        added: [],
        head: null,
      })
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })
})
