import { describe, expect, it } from 'vitest'
import type { Commit, FolderChanges, Incoming, Snapshot } from '../../shared/changes.ts'
import { fakeTransport } from '../domain/fake-transport.ts'
import { runGroup, sessionGroup } from './change-groups.ts'
import type { ShownFolder } from './run-repositories.ts'

const START = '1111111111111111111111111111111111111111'
const END = '2222222222222222222222222222222222222222'
const HEAD = '3333333333333333333333333333333333333333'
const MOVED = '4444444444444444444444444444444444444444'
const SINCE = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
const UNTIL = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'

const COMMIT: Commit = {
  hash: UNTIL,
  subject: 'came in',
  author: 'A',
  time: '2026-01-02T03:04:05+00:00',
  added: 1,
  removed: 0,
}

// A start that was moved past one commit, and the same start left where it was.
const moved: Incoming = { before: MOVED, from: 'origin/main', count: 1, commits: [COMMIT] }
const left = { from: null, count: 0, commits: [] }

// The fake transport, with a host that moves every start it is asked about to MOVED, and what it was
// asked: each call with the arguments it got.
function world(repository = true) {
  const asked: unknown[][] = []
  const transport = {
    ...fakeTransport({ files: {}, paths: { definitionDirs: [], recordsDir: null } }),
    snapshotChanges(...args: [folder: string, of?: 'head']): Promise<Snapshot> {
      asked.push(['snapshot', ...args])
      return Promise.resolve(
        repository
          ? { tree: HEAD, head: 'main', mergeBase: UNTIL }
          : { tree: null, head: null, mergeBase: null },
      )
    },
    incomingChanges(...args: [string, string, string, string?, string?]): Promise<Incoming> {
      asked.push(['incoming', ...args])
      return Promise.resolve(moved)
    },
    diffChanges(...args: [string, string, string?, string?]): Promise<FolderChanges> {
      asked.push(['diff', ...args])
      return Promise.resolve({
        repository,
        patch: '',
        added: repository ? [{ path: 'own.txt', lines: 1 }] : [],
        head: repository ? 'main' : null,
      })
    },
  }
  return { transport, asked }
}

describe('a folder of a session', () => {
  it('moves its start past the incoming commits, and keeps what is left out', async () => {
    const { transport, asked } = world()
    const heads: (string | null)[] = []
    const group = await sessionGroup(
      transport,
      '/work/api',
      { tree: START, mergeBase: SINCE },
      'start',
      (head) => heads.push(head),
    )
    expect(asked).toStrictEqual([
      ['incoming', '/work/api', START, SINCE],
      ['diff', '/work/api', MOVED],
    ])
    expect(group).toMatchObject({
      id: '/work/api',
      name: 'api',
      folder: '/work/api',
      origin: { folder: '/work/api', before: MOVED, after: null },
      from: 'origin/main',
      count: 1,
      commits: [COMMIT],
    })
    expect(group?.set.files.map((file) => file.path)).toEqual(['own.txt'])
    expect(heads).toEqual(['main'])
  })

  it.each([
    ['with no commit', null],
    ['stored without its commit', undefined],
  ])('is compared with its snapshot as it is, %s', async (_, mergeBase) => {
    const { transport, asked } = world()
    const group = await sessionGroup(
      transport,
      '/work/api',
      { tree: START, mergeBase },
      'start',
      () => undefined,
    )
    expect(asked).toStrictEqual([['diff', '/work/api', START]])
    expect(group).toMatchObject({ ...left, origin: { before: START, after: null } })
  })

  it('moves nothing on what is not committed', async () => {
    const { transport, asked } = world()
    const group = await sessionGroup(
      transport,
      '/work/api',
      { tree: START, mergeBase: SINCE },
      'commit',
      () => undefined,
    )
    expect(asked).toStrictEqual([
      ['snapshot', '/work/api', 'head'],
      ['diff', '/work/api', HEAD],
    ])
    expect(group).toMatchObject({ ...left, origin: { before: HEAD, after: null } })
  })

  it.each(['start', 'commit'] as const)(
    'is none outside a repository, compared since %s',
    async (base) => {
      const { transport } = world(false)
      const heads: (string | null)[] = []
      const group = await sessionGroup(
        transport,
        '/tmp/plain',
        { tree: START, mergeBase: null },
        base,
        (head) => heads.push(head),
      )
      expect(group).toBeNull()
      expect(heads).toEqual([])
    },
  )
})

describe('a folder of a run', () => {
  const shown: ShownFolder = {
    folder: '/work/api',
    start: START,
    end: END,
    since: SINCE,
    until: UNTIL,
  }

  it('moves its start up to the commit kept with the end it is compared with, naming that end', async () => {
    const { transport, asked } = world()
    const group = await runGroup(transport, shown, END)
    expect(asked).toStrictEqual([
      ['incoming', '/work/api', START, SINCE, UNTIL, END],
      ['diff', '/work/api', MOVED, undefined, END],
    ])
    expect(group).toMatchObject({
      id: '/work/api',
      name: 'api',
      origin: { folder: '/work/api', before: MOVED, after: END },
      from: 'origin/main',
      count: 1,
      commits: [COMMIT],
    })
    expect(group?.set.files.map((file) => file.path)).toEqual(['own.txt'])
  })

  // A running run and a run shown live are both compared with the working tree.
  it.each([
    ['has no commit for an end', null],
    ['has one', UNTIL],
  ])(
    'moves its start up to where HEAD is now against the working tree, when it %s',
    async (_, until) => {
      const { transport, asked } = world()
      const group = await runGroup(transport, { ...shown, until }, null)
      expect(asked).toStrictEqual([
        ['incoming', '/work/api', START, SINCE],
        ['diff', '/work/api', MOVED],
      ])
      expect(group).toMatchObject({ count: 1, origin: { before: MOVED, after: null } })
    },
  )

  it('moves nothing against an end snapshot that has no commit', async () => {
    const { transport, asked } = world()
    const group = await runGroup(transport, { ...shown, until: null }, END)
    expect(asked).toStrictEqual([['diff', '/work/api', START, undefined, END]])
    expect(group).toMatchObject({ ...left, origin: { before: START, after: END } })
  })

  it.each([
    ['its end snapshot', END],
    ['the working tree', null],
  ])('moves nothing without the commit of its start, against %s', async (_, after) => {
    const { transport, asked } = world()
    const group = await runGroup(transport, { ...shown, since: null }, after)
    expect(asked.map((call) => call[0])).toEqual(['diff'])
    expect(group).toMatchObject({ ...left, origin: { before: START, after } })
  })

  it('is none outside a repository', async () => {
    const { transport } = world(false)
    expect(await runGroup(transport, shown, END)).toBeNull()
  })
})
