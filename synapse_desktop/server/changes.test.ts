import { execFileSync } from 'node:child_process'
import {
  mkdir,
  mkdtemp,
  readdir,
  readFile,
  realpath,
  rm,
  stat,
  symlink,
  truncate,
  writeFile,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { MAX_FILE_BYTES } from '../shared/changes.ts'
import {
  changedFile,
  changesSince,
  commitChanges,
  branchList,
  commitLog,
  folderPosition,
  GIT_BASE_ARGS,
  headPosition,
  headTree,
  snapshotTree,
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

  it('gives the same patch of a new file from the root and from a folder below it', async () => {
    const before = (await snapshotTree(dir))!
    const names = ['new.txt', 'src/new.txt', 'src/[x]*.txt', 'src/x.txt']
    for (const name of names) await put(name, `in ${name}\n`)
    for (const name of names) {
      const fromRoot = await changesSince(dir, before, name)
      expect(fromRoot.patch).toContain(`+in ${name}`)
      expect(fromRoot.patch.match(/^diff --git/gm)).toHaveLength(1)
      expect(await changesSince(join(dir, 'src'), before, name)).toEqual(fromRoot)
    }
    const hash = await commitOf('add', {})
    const fromRoot = await commitChanges(dir, hash, 'src/[x]*.txt')
    expect(fromRoot.patch).toContain('+in src/[x]*.txt')
    expect(await commitChanges(join(dir, 'src'), hash, 'src/[x]*.txt')).toEqual(fromRoot)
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

describe('folderPosition', () => {
  it('is the root, its name, the branch and the lines changed against HEAD', async () => {
    await put('a.txt', 'one\nTWO\nthree\nfour\n')
    expect(await folderPosition(dir)).toEqual({
      repository: true,
      name: basename(dir),
      root: await realpath(dir),
      head: branch(),
      added: 2,
      removed: 1,
    })
  })

  it('answers the same root and name for a folder inside it', async () => {
    await put('src/deep/b.txt', 'b\n')
    const position = await folderPosition(join(dir, 'src', 'deep'))
    expect(position).toMatchObject({ name: basename(dir), root: await realpath(dir) })
  })

  it('counts a staged change, and not an untracked file', async () => {
    await put('a.txt', 'one\ntwo\nthree\nmore\n')
    git('add', 'a.txt')
    await put('loose.txt', 'not counted\n')
    expect(await folderPosition(dir)).toMatchObject({ added: 1, removed: 0 })
  })

  it('counts the staged lines in a repository with no commit', async () => {
    const fresh = await mkdtemp(join(tmpdir(), 'synapse-fresh-'))
    try {
      execFileSync('git', ['init', '-q', '-b', 'start'], { cwd: fresh })
      await writeFile(join(fresh, 'x.txt'), 'x\ny\n')
      execFileSync('git', ['add', 'x.txt'], { cwd: fresh })
      expect(await folderPosition(fresh)).toMatchObject({
        repository: true,
        head: 'start',
        added: 2,
        removed: 0,
      })
    } finally {
      await rm(fresh, { recursive: true, force: true })
    }
  })

  it('is the folder alone outside a repository', async () => {
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      expect(await folderPosition(plain)).toEqual({
        repository: false,
        name: basename(plain),
        root: null,
        head: null,
        added: 0,
        removed: 0,
      })
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('leaves the repository as it was', async () => {
    await put('a.txt', 'one\nTWO\nthree\n')
    const commit = git('rev-parse', 'HEAD').trim()
    const index = await readFile(join(dir, '.git', 'index'))
    const staged = git('diff', '--cached', '--name-only')
    await folderPosition(dir)
    expect(git('rev-parse', 'HEAD').trim()).toBe(commit)
    expect(await readFile(join(dir, '.git', 'index'))).toEqual(index)
    expect(git('diff', '--cached', '--name-only')).toBe(staged)
  })
})

// Commits a change with the message it is given and says its hash.
async function commitOf(message: string, files: Record<string, string>): Promise<string> {
  for (const [name, text] of Object.entries(files)) await put(name, text)
  git('add', '-A')
  git('commit', '-q', '-m', message)
  return git('rev-parse', 'HEAD').trim()
}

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

describe('commitLog with a query', () => {
  const subjects = async (query: string, folder = dir) =>
    (await commitLog(folder, 10, undefined, query)).commits.map((c) => c.subject)

  // Commits a file under a message, as the author given.
  function commitAs(author: string, message: string): void {
    git('commit', '-q', '--allow-empty', `--author=${author} <p@example.org>`, '-m', message)
  }

  it('finds a commit by its message, its author, or the path of a file it changed', async () => {
    await commitOf('Mend the socket', { 'b.txt': 'b\n' })
    commitAs('Wilma Quill', 'second')
    await commitOf('third', { 'src/deep/gadget.txt': 'x\ny\n', 'c.txt': 'c\n' })
    expect(await subjects('socket')).toEqual(['Mend the socket'])
    expect(await subjects('Quill')).toEqual(['second'])
    expect(await subjects('p@example.org')).toEqual(['second'])
    expect(await subjects('deep/gad')).toEqual(['third'])
    const log = await commitLog(dir, 10, undefined, 'gadget')
    // The lines are those of the whole commit.
    expect(log.commits.map((c) => [c.subject, c.added, c.removed])).toEqual([['third', 3, 0]])
    expect(log).toMatchObject({ repository: true, more: false })
    expect(log).not.toHaveProperty('named')
  })

  it('searches the message below the subject, and a path a commit removed or renamed', async () => {
    await commitOf('subject\n\nbody says marmalade', { 'b.txt': 'b\n' })
    git('mv', 'gone.txt', 'kept.txt')
    git('commit', '-q', '-m', 'rename')
    expect(await subjects('marmalade')).toEqual(['subject'])
    expect(await subjects('gone.txt')).toEqual(['rename', 'first'])
  })

  it('lists a commit that matches in more than one way once, newest first along the branch', async () => {
    await commitOf('widget one', { 'widget.txt': '1\n' })
    commitAs('Widget Maker', 'two')
    // A time before that of its parent does not move it down the list.
    execFileSync('git', ['commit', '-q', '--allow-empty', '-m', 'widget three'], {
      cwd: dir,
      env: { ...process.env, ...IDENTITY, GIT_COMMITTER_DATE: '2001-01-01T00:00:00Z' },
    })
    expect(await subjects('widget')).toEqual(['widget three', 'two', 'widget one'])
  })

  it('ignores case, outside ASCII too in a message and an author', async () => {
    commitAs('Zoë Ünger', 'Écrire the Manual')
    await commitOf('other', { 'Docs/ReadMe.md': 'r\n' })
    expect(await subjects('MANUAL')).toEqual(['Écrire the Manual'])
    expect(await subjects('écrire')).toEqual(['Écrire the Manual'])
    expect(await subjects('ZOË ünger')).toEqual(['Écrire the Manual'])
    expect(await subjects('docs/readme')).toEqual(['other'])
  })

  it('takes pattern characters literally in a message, an author and a path', async () => {
    await commitOf('plain', { 'abc.txt': 'x\n' })
    for (const [i, text] of ['a*c', 'a?c', 'a[b]c', 'a\\c', 'a.c'].entries()) {
      await commitOf(`message ${text}`, { [`m${String(i)}`]: 'x\n' })
      commitAs(`author ${text}`, `by ${text}`)
      await commitOf(`path ${String(i)}`, { [`p/${text}`]: 'x\n' })
      expect(await subjects(text), text).toEqual([
        `path ${String(i)}`,
        `by ${text}`,
        `message ${text}`,
      ])
    }
  })

  it('reads a query that starts with a dash as text, and a pattern of paths as text', async () => {
    await commitOf('add --all and -n', { 'b.txt': 'b\n' })
    expect(await subjects('--all')).toEqual(['add --all and -n'])
    expect(await subjects('-n')).toEqual(['add --all and -n'])
    expect(await subjects('--output=made')).toEqual([])
    await expect(stat(join(dir, 'made'))).rejects.toThrow()
    expect(await subjects(':(exclude)b')).toEqual([])
    expect(await subjects('nowhere/../b.txt')).toEqual([])
  })

  it('searches the whole repository from a folder inside it', async () => {
    await commitOf('deep', { 'src/inner.txt': 'x\n' })
    await commitOf('outer', { 'outer.txt': 'x\n' })
    expect(await subjects('outer.txt', join(dir, 'src'))).toEqual(['outer'])
  })

  it('names the commit a commit-ish stands for, and lists it only there', async () => {
    const second = await commitOf('second', { 'b.txt': 'b\n' })
    git('tag', '-a', '-m', 'a tag', 'v1')
    await commitOf('third', { 'c.txt': 'c\n' })
    const main = branch()
    git('checkout', '-q', '-b', 'side', second)
    const side = await commitOf('on side', { 's.txt': 's1\ns2\n' })
    git('checkout', '-q', main)
    for (const query of [second, second.slice(0, 7), 'v1', 'HEAD~1', `${main}^`]) {
      const log = await commitLog(dir, 10, undefined, query)
      expect(log.named?.hash, query).toBe(second)
      expect(log.commits, query).toEqual([])
    }
    // One off the branch, with its own lines.
    for (const query of [side, side.slice(0, 10)]) {
      const log = await commitLog(dir, 10, undefined, query)
      expect(log.named, query).toMatchObject({ hash: side, subject: 'on side', added: 2 })
      expect(log.commits, query).toEqual([])
    }
  })

  it('lists the commits of a branch it names in place of those of HEAD, a page at a time', async () => {
    const main = branch()
    git('checkout', '-q', '-b', 'release')
    await commitOf('one', { 'b.txt': '1\n' })
    await commitOf('two', { 'b.txt': '2\n' })
    git('checkout', '-q', main)
    await commitOf('release notes', { 'c.txt': 'c\n' })
    const first = await commitLog(dir, 2, undefined, 'release')
    expect(first.commits.map((c) => c.subject)).toEqual(['two', 'one'])
    expect(first).not.toHaveProperty('named')
    expect(first.more).toBe(true)
    const next = await commitLog(dir, 2, first.commits[1]?.hash, 'release')
    expect(next.commits.map((c) => c.subject)).toEqual(['first'])
    expect(await headPosition(dir)).toBe(main)
  })

  it('lists the local branches, newest first, and which is checked out', async () => {
    const main = branch()
    git('branch', 'old')
    git('checkout', '-q', '-b', 'feature/new')
    const identity = ['-c', 'user.name=A', '-c', 'user.email=a@example.com']
    execFileSync('git', [...identity, 'commit', '-q', '--allow-empty', '-m', 'later'], {
      cwd: dir,
      env: { ...process.env, GIT_COMMITTER_DATE: '2099-01-01T00:00:00Z' },
    })
    git('checkout', '-q', main)
    const { branches } = await branchList(dir)
    expect(branches[0]).toMatchObject({ name: 'feature/new', current: false })
    expect(branches.map((b) => [b.name, b.current]).sort()).toEqual(
      [
        ['feature/new', false],
        [main, true],
        ['old', false],
      ].sort(),
    )
  })

  it('reads no range, excluded revision or search by pattern as a commit-ish', async () => {
    await commitOf('second', { 'b.txt': 'b\n' })
    for (const query of [
      'HEAD~1..HEAD',
      'HEAD...HEAD~1',
      '^HEAD',
      'HEAD^!',
      'HEAD^@',
      ':/sec.nd',
      'HEAD^{/sec.nd}',
      'HEAD:b.txt',
    ]) {
      expect(await commitLog(dir, 10, undefined, query), query).toEqual({
        repository: true,
        commits: [],
        more: false,
      })
    }
  })

  it('pages the matches, with the named commit on the first page only and in none of them', async () => {
    await commitOf('page one', { 'b.txt': '1\n' })
    const two = await commitOf('page two', { 'b.txt': '2\n' })
    await commitOf('between', { 'c.txt': 'c\n' })
    await commitOf('page three', { 'b.txt': '3\n' })
    await commitOf('page four', { 'b.txt': '4\n' })
    await commitOf('page five', { 'b.txt': '5\n' })
    git('tag', 'page', two)
    const first = await commitLog(dir, 2, undefined, 'page')
    expect(first.named?.hash).toBe(two)
    expect(first.commits.map((c) => c.subject)).toEqual(['page five', 'page four'])
    expect(first.more).toBe(true)
    const next = await commitLog(dir, 2, first.commits[1]?.hash.slice(0, 12), 'page')
    expect(next).not.toHaveProperty('named')
    expect(next.commits.map((c) => c.subject)).toEqual(['page three', 'page one'])
    expect(next.more).toBe(false)
    const exact = await commitLog(dir, 4, undefined, 'page')
    expect(exact.commits).toHaveLength(4)
    expect(exact.more).toBe(false)
  })

  it('follows the first parent, so what a merge brought in is found only by its name', async () => {
    const main = branch()
    git('checkout', '-q', '-b', 'side')
    const side = await commitOf('on side', { 'brought.txt': 's\n' })
    git('checkout', '-q', main)
    git('merge', '-q', '--no-ff', '-m', 'merge', 'side')
    expect(await subjects('brought')).toEqual(['merge'])
    expect(await subjects('on side')).toEqual([])
    expect((await commitLog(dir, 10, undefined, side)).named?.subject).toBe('on side')
  })

  it('names a commit of another branch before the first commit of this one, and outside a repository nothing', async () => {
    const first = git('rev-parse', 'HEAD').trim()
    git('checkout', '-q', '--orphan', 'empty')
    const log = await commitLog(dir, 10, undefined, first)
    expect(log).toMatchObject({ repository: true, commits: [], more: false })
    expect(log.named?.hash).toBe(first)
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      expect(await commitLog(plain, 10, undefined, 'x')).toEqual({
        repository: false,
        commits: [],
        more: false,
      })
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('refuses a query of two lines or with a NUL, and a cursor that is not in the repository', async () => {
    for (const query of ['a\nfirst', 'a\rb', 'a\0b']) {
      await expect(commitLog(dir, 10, undefined, query)).rejects.toMatchObject({
        code: 'bad_request',
      })
    }
    await expect(commitLog(dir, 10, 'abcdef0', 'x')).rejects.toMatchObject({ code: 'not_found' })
  })

  it('leaves the repository as it was', async () => {
    await put('a.txt', 'changed\n')
    const state = async () => ({
      refs: git('for-each-ref'),
      objects: git('count-objects', '-v'),
      index: await readFile(join(dir, '.git', 'index')),
      file: await readFile(join(dir, 'a.txt'), 'utf8'),
    })
    const before = await state()
    await commitLog(dir, 10, undefined, 'first')
    await commitLog(dir, 10, undefined, 'HEAD')
    expect(await state()).toEqual(before)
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

describe('changedFile', () => {
  // Every byte value, the NUL and what is no UTF-8 among them.
  const bytes = (first: number) =>
    Buffer.from(Array.from({ length: 512 }, (_, i) => (i + first) % 256))
  const OLD = bytes(0)
  const NEW = bytes(7)

  async function putBytes(name: string, content: Buffer): Promise<void> {
    await mkdir(join(dir, name, '..'), { recursive: true })
    await writeFile(join(dir, name), content)
  }

  function commit(): string {
    git('add', '-A')
    git('commit', '-q', '-m', 'image')
    return git('rev-parse', 'HEAD').trim()
  }

  const read = async (...args: Parameters<typeof changedFile>) => {
    const file = await changedFile(...args)
    expect(file.base64).not.toBeNull()
    const content = Buffer.from(file.base64!, 'base64')
    expect(file.size).toBe(content.length)
    return content
  }

  // Every file of the git directory with its content.
  async function gitDirectory(): Promise<string[]> {
    const root = join(dir, '.git')
    const entries = await readdir(root, { recursive: true, withFileTypes: true })
    const files = entries.filter((entry) => entry.isFile())
    const found = await Promise.all(
      files.map(async (entry) => {
        const name = join(entry.parentPath, entry.name)
        return `${name} ${(await readFile(name)).toString('base64')}`
      }),
    )
    return found.sort()
  }

  it('gives the bytes on disk, of a commit, of its tree and of its first parent', async () => {
    await putBytes('pictures/a.png', OLD)
    const first = commit()
    await putBytes('pictures/a.png', NEW)
    const second = commit()
    const onDisk = bytes(99)
    await putBytes('pictures/a.png', onDisk)
    expect(await read(dir, 'pictures/a.png')).toEqual(onDisk)
    expect(await read(dir, 'pictures/a.png', second)).toEqual(NEW)
    expect(await read(dir, 'pictures/a.png', second.slice(0, 7))).toEqual(NEW)
    expect(await read(dir, 'pictures/a.png', git('rev-parse', `${first}^{tree}`).trim())).toEqual(
      OLD,
    )
    expect(await read(dir, 'pictures/a.png', second, true)).toEqual(OLD)
  })

  it('names the file from the root of the repository, also from a folder inside it', async () => {
    await putBytes('pictures/a.PNG', OLD)
    const first = commit()
    await put('sub/inner.txt', 'x\n')
    const inside = join(dir, 'sub')
    expect(await read(inside, 'pictures/a.PNG')).toEqual(OLD)
    expect(await read(inside, 'pictures/a.PNG', first)).toEqual(OLD)
  })

  it('takes a name as a name and not as a pattern', async () => {
    await putBytes('a1.png', OLD)
    const first = commit()
    await expect(changedFile(dir, 'a*.png', first)).rejects.toMatchObject({ code: 'not_found' })
    await putBytes('[x] é.png', NEW)
    expect(await read(dir, '[x] é.png', commit())).toEqual(NEW)
  })

  it('gives a version of exactly 5 MB, and only the size of one byte more', async () => {
    await putBytes('full.png', Buffer.alloc(MAX_FILE_BYTES, 1))
    await putBytes('over.png', Buffer.alloc(MAX_FILE_BYTES + 1, 2))
    const hash = commit()
    for (const at of [undefined, hash]) {
      expect((await read(dir, 'full.png', at)).length).toBe(5 * 1024 * 1024)
      expect(await changedFile(dir, 'over.png', at)).toEqual({
        size: 5 * 1024 * 1024 + 1,
        base64: null,
      })
    }
  })

  // Windows would write the whole file out.
  it.skipIf(process.platform === 'win32')(
    'does not read a file over the limit into memory',
    async () => {
      // A sparse file larger than the most one buffer can be read from a file.
      await putBytes('huge.png', Buffer.alloc(0))
      await truncate(join(dir, 'huge.png'), 3 * 1024 ** 3)
      expect(await changedFile(dir, 'huge.png')).toEqual({ size: 3 * 1024 ** 3, base64: null })
    },
  )

  it.each(['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg'])('reads a %s, in any case', async (end) => {
    await putBytes(`a.${end}`, OLD)
    await putBytes(`b.${end.toUpperCase()}`, NEW)
    expect(await read(dir, `a.${end}`)).toEqual(OLD)
    expect(await read(dir, `b.${end.toUpperCase()}`)).toEqual(NEW)
  })

  it.each([
    ['', undefined, undefined],
    ['/etc/a.png', undefined, undefined],
    ['C:/a.png', undefined, undefined],
    ['../a.png', undefined, undefined],
    ['pictures/../a.png', undefined, undefined],
    ['pictures\\a.png', undefined, undefined],
    ['a\0.png', undefined, undefined],
    ['.git/config', undefined, undefined],
    ['sub/.GIT/config', undefined, undefined],
    ['.git', 'abcdef0', undefined],
    ['a.png', undefined, true],
    ['a.png', 'HEAD', undefined],
    ['a.png', '--all', undefined],
  ])('refuses %j at %s with parent %s before anything is read', async (path, at, parent) => {
    // The folder is not there, so a refusal that came after looking would be another one.
    await expect(changedFile(join(dir, 'nope'), path, at, parent)).rejects.toMatchObject({
      code: 'bad_request',
    })
  })

  it("reads a file of any kind, also with a name that only looks like git's", async () => {
    for (const name of ['notes.txt', 'a.bmp', 'png', '.gitignore', 'a.git/config']) {
      await putBytes(name, OLD)
    }
    const hash = commit()
    for (const name of ['notes.txt', 'a.bmp', 'png', '.gitignore', 'a.git/config']) {
      await putBytes(name, NEW)
      expect(await read(dir, name)).toEqual(NEW)
      expect(await read(dir, name, hash)).toEqual(OLD)
    }
  })

  // Making a symbolic link needs a privilege on Windows.
  it.skipIf(process.platform === 'win32')(
    'refuses a symbolic link on disk, and a folder that leads out of the repository or into .git',
    async () => {
      const outside = await mkdtemp(join(tmpdir(), 'synapse-outside-'))
      try {
        await writeFile(join(outside, 'secret.png'), OLD)
        await putBytes('real.png', OLD)
        await symlink(join(dir, 'real.png'), join(dir, 'link.png'))
        await symlink(outside, join(dir, 'out'))
        await symlink(join(dir, '.git'), join(dir, 'inner'))
        await expect(changedFile(dir, 'inner/config')).rejects.toMatchObject({ code: 'forbidden' })
        await expect(changedFile(dir, 'link.png')).rejects.toMatchObject({ code: 'forbidden' })
        await expect(changedFile(dir, 'out/secret.png')).rejects.toMatchObject({
          code: 'forbidden',
        })
      } finally {
        await rm(outside, { recursive: true, force: true })
      }
    },
  )

  it('says not found for a missing file, object, parent or repository', async () => {
    await putBytes('folder.png/inner.png', OLD)
    const hash = commit()
    const first = git('rev-list', '--max-parents=0', 'HEAD').trim()
    const plain = await mkdtemp(join(tmpdir(), 'synapse-plain-'))
    try {
      await writeFile(join(plain, 'a.png'), OLD)
      for (const args of [
        [dir, 'nope.png'],
        [dir, 'a.txt/nope.png'],
        [dir, 'folder.png'],
        [dir, 'nope.png', hash],
        [dir, 'folder.png', hash],
        [dir, 'folder.png/inner.png', 'abcdef0'],
        [dir, 'folder.png/inner.png', hash, true],
        [dir, 'folder.png/inner.png', first, true],
        [join(dir, 'nope'), 'a.png'],
        [plain, 'a.png'],
      ] as Parameters<typeof changedFile>[]) {
        await expect(changedFile(...args), args.join(' ')).rejects.toMatchObject({
          code: 'not_found',
        })
      }
    } finally {
      await rm(plain, { recursive: true, force: true })
    }
  })

  it('leaves the index, the refs and the objects as they were', async () => {
    await putBytes('a.png', OLD)
    const hash = commit()
    await putBytes('a.png', NEW)
    await putBytes('new.png', NEW)
    const before = await gitDirectory()
    await read(dir, 'a.png')
    await read(dir, 'new.png')
    await read(dir, 'a.png', hash)
    await expect(changedFile(dir, 'new.png', hash, true)).rejects.toMatchObject({
      code: 'not_found',
    })
    expect(await gitDirectory()).toEqual(before)
  })
})
