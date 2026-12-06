import { execFileSync } from 'node:child_process'
import {
  mkdir,
  mkdtemp,
  readdir,
  readFile,
  realpath,
  rm,
  symlink,
  writeFile,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, dirname, join, sep } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { MAX_FILE_BYTES } from '../shared/changes.ts'
import { openChangedFile, openCommand, runOpener, type Opener } from './open-file.ts'

const IDENTITY = {
  GIT_AUTHOR_NAME: 'A',
  GIT_AUTHOR_EMAIL: 'a@example.com',
  GIT_COMMITTER_NAME: 'A',
  GIT_COMMITTER_EMAIL: 'a@example.com',
}

// Every byte value, the NUL and what is no UTF-8 among them.
const bytes = (first: number) =>
  Buffer.from(Array.from({ length: 512 }, (_, i) => (i + first) % 256))
const OLD = bytes(0)
const NEW = bytes(7)

let dir: string
let opened: string[]
// The temporary folders made for the opened files.
const scratch: string[] = []

const record: Opener = (path) => {
  opened.push(path)
  if (!path.startsWith(dir)) scratch.push(dirname(path))
  return Promise.resolve()
}

function git(...args: string[]): string {
  return execFileSync('git', args, { cwd: dir, env: { ...process.env, ...IDENTITY } }).toString()
}

async function put(name: string, content: Buffer): Promise<void> {
  await mkdir(join(dir, name, '..'), { recursive: true })
  await writeFile(join(dir, name), content)
}

function commit(): string {
  git('add', '-A')
  git('commit', '-q', '-m', 'image')
  return git('rev-parse', 'HEAD').trim()
}

// Every file of the repository, the git directory's too, with its content.
async function everything(): Promise<string[]> {
  const entries = await readdir(dir, { recursive: true, withFileTypes: true })
  const found = await Promise.all(
    entries
      .filter((entry) => entry.isFile())
      .map(async (entry) => {
        const name = join(entry.parentPath, entry.name)
        return `${name} ${(await readFile(name)).toString('base64')}`
      }),
  )
  return found.sort()
}

// The temporary folders that opening makes.
async function openFolders(): Promise<string[]> {
  return (await readdir(tmpdir())).filter((name) => name.startsWith('synapse-open-')).sort()
}

beforeEach(async () => {
  // Resolved, since the opener is given the file's real path.
  dir = await realpath(await mkdtemp(join(tmpdir(), 'synapse-open-test-')))
  opened = []
  git('init', '-q')
})

afterEach(async () => {
  for (const folder of [dir, ...scratch.splice(0)]) {
    await rm(folder, { recursive: true, force: true })
  }
})

describe('openChangedFile', () => {
  it('opens the file of the working tree, also from a folder inside the repository', async () => {
    await put('pictures/a.png', OLD)
    await put('sub/inner.txt', OLD)
    await openChangedFile(record, dir, 'pictures/a.png')
    await openChangedFile(record, join(dir, 'sub'), 'pictures/a.png')
    const file = join(dir, 'pictures', 'a.png')
    expect(opened).toEqual([file, file])
  })

  it('opens a commit’s version and its parent’s from files outside the repository', async () => {
    await put('pictures/a.png', OLD)
    commit()
    await put('pictures/a.png', NEW)
    const second = commit()
    await put('pictures/a.png', bytes(99))
    const before = await everything()
    await openChangedFile(record, dir, 'pictures/a.png', second)
    await openChangedFile(record, dir, 'pictures/a.png', second, true)
    await openChangedFile(record, dir, 'pictures/a.png')
    expect(await everything()).toEqual(before)
    const [current, parent] = opened as [string, string, string]
    for (const copy of [current, parent]) {
      expect(basename(copy)).toBe('a.png')
      expect(copy.startsWith(dir + sep)).toBe(false)
      expect(dirname(dirname(copy))).toBe(tmpdir())
    }
    expect(dirname(current)).not.toBe(dirname(parent))
    expect(await readFile(current)).toEqual(NEW)
    expect(await readFile(parent)).toEqual(OLD)
  })

  it('writes a version over the limit whole', async () => {
    const big = Buffer.alloc(MAX_FILE_BYTES + 1, 3)
    await put('big.png', big)
    const hash = commit()
    await openChangedFile(record, dir, 'big.png', hash)
    expect((await readFile(opened[0]!)).equals(big)).toBe(true)
  })

  it.each(['png', 'jpg', 'jpeg', 'gif', 'webp'])('opens a %s, in any case', async (end) => {
    await put(`a.${end}`, OLD)
    await put(`b.${end.toUpperCase()}`, NEW)
    await openChangedFile(record, dir, `a.${end}`)
    await openChangedFile(record, dir, `b.${end.toUpperCase()}`)
    expect(opened).toHaveLength(2)
  })

  it.each(['a.svg', 'b.SVG', 'a.txt', 'a.bmp', 'sub/../a.png'])('refuses %s', async (path) => {
    for (const name of ['a.svg', 'b.SVG', 'a.txt', 'a.bmp', 'a.png', 'sub/x']) await put(name, OLD)
    const hash = commit()
    for (const at of [undefined, hash]) {
      await expect(openChangedFile(record, dir, path, at)).rejects.toMatchObject({
        code: 'bad_request',
      })
    }
    expect(opened).toEqual([])
  })

  // Making a symbolic link needs a privilege on Windows.
  it.skipIf(process.platform === 'win32')('refuses a symbolic link on disk', async () => {
    await put('real.png', OLD)
    await symlink(join(dir, 'real.png'), join(dir, 'link.png'))
    await expect(openChangedFile(record, dir, 'link.png')).rejects.toMatchObject({
      code: 'forbidden',
    })
    expect(opened).toEqual([])
  })

  it('opens nothing for a file or a version that is not there', async () => {
    await put('a.png', OLD)
    const hash = commit()
    await expect(openChangedFile(record, dir, 'nope.png')).rejects.toMatchObject({
      code: 'not_found',
    })
    await expect(openChangedFile(record, dir, 'a.png', hash, true)).rejects.toMatchObject({
      code: 'not_found',
    })
    expect(opened).toEqual([])
  })

  it('says unavailable when the opener fails, and keeps no temporary file', async () => {
    await put('a.png', OLD)
    const hash = commit()
    const folders = await openFolders()
    const failing: Opener = () => Promise.reject(new Error('no opener'))
    for (const at of [undefined, hash]) {
      await expect(openChangedFile(failing, dir, 'a.png', at)).rejects.toMatchObject({
        code: 'unavailable',
        message: 'the file could not be opened: no opener',
      })
    }
    expect(await openFolders()).toEqual(folders)
  })
})

describe('openCommand', () => {
  it('names the system’s opener, with the path as one argument', () => {
    expect(openCommand('darwin', '/t/a b.png', {})).toMatchObject({
      file: 'open',
      args: ['/t/a b.png'],
    })
    expect(openCommand('linux', '/t/a b.png', {})).toMatchObject({
      file: 'xdg-open',
      args: ['/t/a b.png'],
    })
    expect(openCommand('win32', 'C:\\t\\a,b.png', { SystemRoot: 'D:\\Win' })).toEqual({
      file: 'D:\\Win\\explorer.exe',
      args: ['"C:\\t\\a,b.png"'],
      verbatim: true,
      exitTells: false,
    })
  })
})

describe('runOpener', () => {
  const node = (script: string, exitTells = true) => ({
    file: process.execPath,
    args: ['-e', script],
    verbatim: false,
    exitTells,
  })

  it('fails for a program that is not there, and for one that says it failed', async () => {
    const absent = { file: join(dir, 'no-opener'), args: [], verbatim: false, exitTells: false }
    await expect(runOpener(absent)).rejects.toThrow('ENOENT')
    await expect(runOpener(node('process.exit(3)'))).rejects.toThrow('ended with 3')
  })

  it('succeeds for one that ends well, tells nothing by its exit or keeps running', async () => {
    await runOpener(node(''))
    await runOpener(node('process.exit(1)', false))
    await runOpener(node('setTimeout(() => {}, 2000)'), 50)
  })
})
