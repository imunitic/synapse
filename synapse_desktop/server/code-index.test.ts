import { execFileSync } from 'node:child_process'
import { chmod, mkdir, mkdtemp, readFile, realpath, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { defaultConfig } from '../shared/calls.ts'
import type { AppConfig, CodeIndexState } from '../shared/transport.ts'
import { createCodeIndexes, type CodeIndexes } from './code-index.ts'
import { runCli } from './cli.ts'

// A `synapse` that lists what `list.json` says, and whose refresh writes its arguments to
// `started`, waits for the file `go` and ends as the file `fail` says, if it is there.
const STAND_IN = `#!/bin/sh
here=$(dirname "$0")
if [ "$2" = list ]; then echo list >> "$here/listed"; cat "$here/list.json"; exit; fi
echo "$* $MARK" >> "$here/started"
while [ ! -e "$here/go" ]; do sleep 0.02; done
if [ -e "$here/fail" ]; then echo first >&2; cat "$here/fail" >&2; exit 3; fi
`

let dir: string
let bin: string
let repo: string
let config: AppConfig
let indexes: CodeIndexes

beforeEach(async () => {
  dir = await realpath(await mkdtemp(join(tmpdir(), 'synapse-code-index-')))
  bin = join(dir, 'bin')
  repo = join(dir, 'widget')
  await mkdir(bin)
  await mkdir(join(repo, 'src'), { recursive: true })
  execFileSync('git', ['init', '-q'], { cwd: repo })
  await writeFile(join(bin, 'synapse'), STAND_IN)
  await chmod(join(bin, 'synapse'), 0o755)
  await list([])
  config = {
    ...defaultConfig,
    env: { PATH: `${bin}:${process.env.PATH ?? ''}`, MARK: 'marked' },
  }
  indexes = createCodeIndexes()
})

afterEach(async () => {
  // A refresh that still waits ends before its folder goes.
  await writeFile(join(bin, 'go'), '')
  await vi.waitFor(async () => expect((await state()).state).not.toBe('running'), 5000)
  await rm(dir, { recursive: true, force: true })
})

const BUILT = { built: '2026-12-15 10:26', head: 'abc123' }
const STAMP = '2026-12-15 10:26 abc123'

const list = (
  entries: { namespace: string; root: string; state: string; built?: string; head?: string }[],
) =>
  writeFile(
    join(bin, 'list.json'),
    JSON.stringify(entries.map((entry) => ({ ...BUILT, ...entry }))),
  )

const states = (...folders: string[]) => indexes.states(folders, runCli, config)

async function state(folder = repo): Promise<CodeIndexState> {
  const [only] = await states(folder)
  if (only === undefined) throw new Error('no state')
  return only
}

const refresh = (folder = repo) => indexes.refresh(folder, process.env, config)

const lines = async (name: string) =>
  (await readFile(join(bin, name), 'utf8').catch(() => '')).split('\n').filter(Boolean)

const ended = () =>
  vi.waitFor(async () => {
    const now = await state()
    expect(now.state).not.toBe('running')
    return now
  }, 5000)

describe.skipIf(process.platform === 'win32')('the state of a code index', () => {
  it('is none outside a repository and for a folder that is not there, without asking for the list', async () => {
    const gone = join(dir, 'gone')
    const none = { state: 'none', namespace: null, stamp: null, root: null, error: null }
    expect(await states(dir, gone)).toEqual([
      { folder: dir, ...none },
      { folder: gone, ...none },
    ])
    expect(await lines('listed')).toEqual([])
  })

  it('is missing without an index, and with one that is gone or unknown', async () => {
    const missing = {
      folder: repo,
      state: 'missing',
      namespace: null,
      stamp: null,
      root: repo,
      error: null,
    }
    expect(await state()).toEqual(missing)
    await list([
      { namespace: 'widget@old', root: repo, state: 'gone' },
      { namespace: 'widget@older', root: '', state: 'unknown' },
    ])
    expect(await state()).toEqual(missing)
  })

  it('is current or behind as the list says, for each folder of the repository, in their order', async () => {
    const src = join(repo, 'src')
    for (const is of ['current', 'behind']) {
      await list([
        { namespace: 'widget@old', root: repo, state: 'gone' },
        { namespace: 'widget@main', root: join(repo, 'src', '..'), state: is },
      ])
      const there = { state: is, namespace: 'widget@main', stamp: STAMP, root: repo, error: null }
      expect(await states(src, dir, repo)).toEqual([
        { folder: src, ...there },
        { folder: dir, state: 'none', namespace: null, stamp: null, root: null, error: null },
        { folder: repo, ...there },
      ])
    }
    // Once for each request, whatever the number of folders.
    expect(await lines('listed')).toHaveLength(2)
  })

  it('has another stamp once the index is built again or of another commit', async () => {
    const index = { namespace: 'widget@main', root: repo, state: 'current' }
    await list([{ ...index, built: '2026-12-15 10:26', head: 'abc' }])
    expect(await state()).toMatchObject({ state: 'current', stamp: '2026-12-15 10:26 abc' })
    await list([{ ...index, built: '2026-12-15 10:27', head: 'abc' }])
    expect(await state()).toMatchObject({ state: 'current', stamp: '2026-12-15 10:27 abc' })
    await list([{ ...index, built: '2026-12-15 10:27', head: 'def' }])
    expect(await state()).toMatchObject({ state: 'current', stamp: '2026-12-15 10:27 def' })
  })

  it('cannot be said when the list cannot be read', async () => {
    await writeFile(join(bin, 'list.json'), 'not json')
    await expect(state()).rejects.toMatchObject({ code: 'unavailable' })
    await list([])
  })
})

describe.skipIf(process.platform === 'win32')('a refresh', () => {
  it('answers at once, runs for the top folder in the environment of the app, and is followed', async () => {
    await refresh(join(repo, 'src'))
    expect(await state()).toMatchObject({ state: 'running', namespace: null, root: repo })
    await list([{ namespace: 'widget@main', root: repo, state: 'behind' }])
    expect(await state()).toMatchObject({ state: 'running', namespace: 'widget@main' })
    await list([{ namespace: 'widget@main', root: repo, state: 'current' }])
    await writeFile(join(bin, 'go'), '')
    expect(await ended()).toMatchObject({ state: 'current', error: null })
    expect(await lines('started')).toEqual([`index refresh --repo ${repo} marked`])
  })

  it('is one at a time for a repository, also when two are asked for at once', async () => {
    await Promise.all([refresh(), refresh(join(repo, 'src'))])
    await refresh()
    await writeFile(join(bin, 'go'), '')
    await ended()
    expect(await lines('started')).toHaveLength(1)
    await refresh()
    await ended()
    expect(await lines('started')).toHaveLength(2)
  })

  it('that fails says why in its last line, until the index is there or another one starts', async () => {
    await writeFile(join(bin, 'go'), '')
    await writeFile(join(bin, 'fail'), 'no files to index\n')
    await refresh()
    expect(await ended()).toEqual({
      folder: repo,
      state: 'failed',
      namespace: null,
      stamp: null,
      root: repo,
      error: 'no files to index',
    })
    // With an index that can be read, the failure is beside its state.
    await list([{ namespace: 'widget@main', root: repo, state: 'behind' }])
    expect(await state()).toMatchObject({ state: 'behind', error: 'no files to index' })
    await list([{ namespace: 'widget@main', root: repo, state: 'current' }])
    expect(await state()).toMatchObject({ state: 'current', error: null })

    await list([])
    await refresh()
    expect(await ended()).toMatchObject({ state: 'failed' })
    await rm(join(bin, 'fail'))
    await refresh()
    expect(await ended()).toMatchObject({ state: 'missing', error: null })
  })

  it('that cannot be started is a failure too', async () => {
    await indexes.refresh(repo, process.env, { ...config, env: { PATH: join(dir, 'empty') } })
    expect((await ended()).error).toMatch(/synapse could not be run/)
  })

  it('is refused outside a repository', async () => {
    await expect(refresh(dir)).rejects.toMatchObject({ code: 'bad_request' })
    await expect(refresh(join(dir, 'gone'))).rejects.toMatchObject({ code: 'bad_request' })
    expect(await lines('started')).toEqual([])
  })

  it('ends with the host', async () => {
    const before = new Set(process.listeners('exit'))
    await refresh()
    await vi.waitFor(async () => expect(await lines('started')).toHaveLength(1), 5000)
    const added = process.listeners('exit').filter((listener) => !before.has(listener))
    expect(added).toHaveLength(1)
    added[0]?.(0)
    expect(await ended()).toMatchObject({
      state: 'failed',
      error: 'synapse index refresh ended with a signal',
    })
    expect(process.listeners('exit').every((listener) => before.has(listener))).toBe(true)
  })
})
