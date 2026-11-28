import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  baselineOf,
  ensureBaseline,
  followBaseline,
  followFolder,
  followHead,
  followOtherHead,
  hideFolder,
  keepBaseline,
  onBaselineChange,
  showFolder,
} from './change-baselines.ts'
import { memoryStorage } from './memory-storage.ts'

const TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

// The commit a host here answers with a tree, which shows whether the two stay together.
const commitOf = (tree: string) => `commit-of-${tree}`

beforeEach(() => {
  vi.stubGlobal('sessionStorage', memoryStorage())
  keepBaseline('s1', null)
  keepBaseline('s2', null)
})

afterEach(() => {
  vi.unstubAllGlobals()
})

describe('a session baseline', () => {
  it('is taken once, from the folder the host says, and kept', async () => {
    const asked: string[] = []
    const transport = {
      snapshotChanges: (folder: string) => {
        asked.push(folder)
        return Promise.resolve({ tree: TREE, head: 'main', mergeBase: commitOf(TREE) })
      },
    }
    await ensureBaseline(transport, 's1', '/work/widget')
    await ensureBaseline(transport, 's1', '/work/widget')
    expect(baselineOf('s1')).toEqual({
      folder: '/work/widget',
      tree: TREE,
      mergeBase: commitOf(TREE),
      head: 'main',
    })
    expect(asked).toEqual(['/work/widget'])
  })

  it('has no snapshot for a folder that is not in a repository, and is none when git cannot be asked', async () => {
    await ensureBaseline(
      { snapshotChanges: () => Promise.resolve({ tree: null, head: null, mergeBase: null }) },
      's1',
      '/plain',
    )
    expect(baselineOf('s1')).toEqual({
      folder: '/plain',
      tree: null,
      mergeBase: null,
      head: null,
    })
    await ensureBaseline({ snapshotChanges: () => Promise.reject(new Error('no git')) }, 's2', '/x')
    expect(baselineOf('s2')).toBeNull()
  })

  it('tells those who listen when one is kept or dropped, until they stop', () => {
    let told = 0
    const stop = onBaselineChange(() => (told += 1))
    keepBaseline('s1', { folder: '/a', tree: TREE })
    keepBaseline('s1', null)
    stop()
    keepBaseline('s1', { folder: '/a', tree: TREE })
    expect(told).toBe(2)
    keepBaseline('s1', null)
  })
})

describe('the baseline of a session that a conversation was found in', () => {
  const answering = (tree: string | null, asked: string[] = []) => ({
    snapshotChanges: (folder: string) => {
      asked.push(folder)
      const mergeBase = tree === null ? null : commitOf(tree)
      return Promise.resolve({ tree, head: tree === null ? null : 'main', mergeBase })
    },
  })

  it('is taken for the folder the harness works in, in place of the one the session began in', async () => {
    await ensureBaseline(answering(null), 's1', '/home/me')
    expect(baselineOf('s1')).toEqual({
      folder: '/home/me',
      tree: null,
      mergeBase: null,
      head: null,
    })
    await followBaseline(answering(TREE), 's1', '/home/me/widget', 'claude-1')
    expect(baselineOf('s1')).toEqual({
      folder: '/home/me/widget',
      tree: TREE,
      mergeBase: commitOf(TREE),
      source: 'claude-1',
      head: 'main',
    })
  })

  it('is taken once for a conversation, and again for the next one', async () => {
    const asked: string[] = []
    await followBaseline(answering(TREE, asked), 's1', '/w/a', 'claude-1')
    await followBaseline(answering(TREE, asked), 's1', '/w/a', 'claude-1')
    expect(asked).toEqual(['/w/a'])
    await followBaseline(answering('b'.repeat(40), asked), 's1', '/w/b', 'codex-2')
    expect(baselineOf('s1')).toMatchObject({
      folder: '/w/b',
      mergeBase: commitOf('b'.repeat(40)),
      source: 'codex-2',
    })
  })

  it('leaves the baseline it has when git cannot be asked', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: TREE })
    await followBaseline(
      { snapshotChanges: () => Promise.reject(new Error('no git')) },
      's1',
      '/w/b',
      'claude-1',
    )
    expect(baselineOf('s1')).toEqual({ folder: '/w/a', tree: TREE })
  })
})

describe('a session that switches branches', () => {
  const OTHER = 'b'.repeat(40)
  const THIRD = 'c'.repeat(40)

  // Answers each snapshot with the next tree, at the position it is given.
  function snapshots(trees: string[], head: string, asked: string[] = []) {
    return {
      snapshotChanges: (folder: string) => {
        asked.push(folder)
        const tree = trees.shift() ?? null
        const mergeBase = tree === null ? null : commitOf(tree)
        return Promise.resolve({ tree, head, mergeBase })
      },
    }
  }

  it('takes a new snapshot for a branch it has not been on, and keeps the one it left', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, mergeBase: commitOf(TREE), head: 'main' })
    const asked: string[] = []
    await followHead(snapshots([OTHER], 'other', asked), 's1', 'other')
    expect(asked).toEqual(['/w'])
    expect(baselineOf('s1')).toEqual({
      folder: '/w',
      tree: OTHER,
      mergeBase: commitOf(OTHER),
      head: 'other',
      switched: true,
      kept: { main: { tree: TREE, mergeBase: commitOf(TREE), switched: false } },
    })
  })

  it('switches back to the snapshot it kept, without taking one, and keeps both', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, mergeBase: commitOf(TREE), head: 'main' })
    await followHead(snapshots([OTHER], 'other'), 's1', 'other')
    const asked: string[] = []
    await followHead(snapshots([THIRD], 'main', asked), 's1', 'main')
    expect(asked).toEqual([])
    expect(baselineOf('s1')).toEqual({
      folder: '/w',
      tree: TREE,
      mergeBase: commitOf(TREE),
      head: 'main',
      switched: false,
      kept: { other: { tree: OTHER, mergeBase: commitOf(OTHER), switched: true } },
    })
    await followHead(snapshots([THIRD], 'other', asked), 's1', 'other')
    expect(asked).toEqual([])
    expect(baselineOf('s1')).toMatchObject({
      tree: OTHER,
      mergeBase: commitOf(OTHER),
      head: 'other',
      switched: true,
    })
  })

  it('changes nothing on the same branch, for a null position, or outside a repository', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, head: 'main' })
    const asked: string[] = []
    await followHead(snapshots([OTHER], 'main', asked), 's1', 'main')
    await followHead(snapshots([OTHER], 'main', asked), 's1', null)
    keepBaseline('s2', { folder: '/plain', tree: null, head: null })
    await followHead(snapshots([OTHER], 'x', asked), 's2', 'x')
    expect(asked).toEqual([])
    expect(baselineOf('s1')).toEqual({ folder: '/w', tree: TREE, head: 'main' })
    expect(baselineOf('s2')).toEqual({ folder: '/plain', tree: null, head: null })
  })

  it('gives a baseline kept before positions were the one it is told of, without a snapshot', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE })
    const asked: string[] = []
    await followHead(snapshots([OTHER], 'main', asked), 's1', 'main')
    expect(asked).toEqual([])
    expect(baselineOf('s1')).toEqual({ folder: '/w', tree: TREE, head: 'main' })
  })

  it('takes one snapshot at a time, and keeps the baseline when git cannot be asked', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, head: 'main' })
    const asked: string[] = []
    const transport = snapshots([OTHER, THIRD], 'other', asked)
    await Promise.all([followHead(transport, 's1', 'other'), followHead(transport, 's1', 'other')])
    expect(asked).toEqual(['/w'])
    keepBaseline('s2', { folder: '/w', tree: TREE, head: 'main' })
    await followHead({ snapshotChanges: () => Promise.reject(new Error('no git')) }, 's2', 'other')
    expect(baselineOf('s2')).toEqual({ folder: '/w', tree: TREE, head: 'main' })
  })

  it('lets go of the snapshot when the session took another baseline meanwhile', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, head: 'main' })
    const transport = {
      snapshotChanges: () => {
        keepBaseline('s1', { folder: '/v', tree: THIRD, head: 'main', source: 'codex-2' })
        return Promise.resolve({ tree: OTHER, head: 'other', mergeBase: commitOf(OTHER) })
      },
    }
    await followHead(transport, 's1', 'other')
    expect(baselineOf('s1')).toEqual({ folder: '/v', tree: THIRD, head: 'main', source: 'codex-2' })
  })
})

describe('the baseline of a session moved to a folder a person typed', () => {
  const at = (trees: Record<string, string | null>, asked: string[] = []) => ({
    snapshotChanges: (folder: string) => {
      asked.push(folder)
      const tree = trees[folder] === undefined ? TREE : trees[folder]
      const mergeBase = tree === null ? null : commitOf(tree)
      return Promise.resolve({ tree, head: 'main', mergeBase })
    },
  })

  it('moves to the folder, keeps the one it leaves, and restores it on the way back', async () => {
    const asked: string[] = []
    keepBaseline('s1', {
      folder: '/w/widget',
      tree: 'aaa',
      mergeBase: commitOf('aaa'),
      head: 'main',
      source: 'claude-1',
    })
    expect(
      await followFolder(at({ '/w/widget-2': 'bbb' }, asked), 's1', ' /w/widget-2 '),
    ).toBeNull()
    expect(baselineOf('s1')).toMatchObject({
      folder: '/w/widget-2',
      tree: 'bbb',
      mergeBase: commitOf('bbb'),
      source: 'claude-1',
    })
    expect(await followFolder(at({}, asked), 's1', '/w/widget')).toBeNull()
    expect(baselineOf('s1')).toMatchObject({
      folder: '/w/widget',
      tree: 'aaa',
      mergeBase: commitOf('aaa'),
    })
    expect(baselineOf('s1')?.others?.['/w/widget-2']).toMatchObject({
      tree: 'bbb',
      mergeBase: commitOf('bbb'),
    })
    expect(asked).toEqual(['/w/widget-2'])
  })

  it('says why it did not move, and changes nothing', async () => {
    const asked: string[] = []
    expect(await followFolder(at({}, asked), 's1', '/w/a')).toMatch(/not taken yet/)
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa' })
    expect(await followFolder(at({}, asked), 's1', '  ')).toMatch(/Type the path/)
    expect(await followFolder(at({ '/plain': null }, asked), 's1', '/plain')).toMatch(
      /not in a git repository/,
    )
    const refusing = { snapshotChanges: () => Promise.reject(new Error('the folder is not there')) }
    expect(await followFolder(refusing, 's1', '/gone')).toBe('the folder is not there')
    expect(await followFolder(at({}, asked), 's1', '/w/a')).toBeNull()
    expect(baselineOf('s1')).toEqual({ folder: '/w/a', tree: 'aaa' })
  })
})

describe('the folders a session shows next to its current one', () => {
  const OTHER = 'b'.repeat(40)
  const THIRD = 'c'.repeat(40)

  const at = (trees: Record<string, string | null>, asked: string[] = [], head = 'main') => ({
    snapshotChanges: (folder: string) => {
      asked.push(folder)
      const tree = trees[folder] === undefined ? TREE : trees[folder]
      const mergeBase = tree === null ? null : commitOf(tree)
      return Promise.resolve({ tree, head, mergeBase })
    },
  })

  it('takes one snapshot of a new folder, and keeps it in others and shown', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa', head: 'main' })
    const asked: string[] = []
    expect(await showFolder(at({ '/w/b': OTHER }, asked), 's1', ' /w/b ')).toBeNull()
    expect(asked).toEqual(['/w/b'])
    expect(baselineOf('s1')).toEqual({
      folder: '/w/a',
      tree: 'aaa',
      head: 'main',
      others: {
        '/w/b': { folder: '/w/b', tree: OTHER, mergeBase: commitOf(OTHER), head: 'main' },
      },
      shown: ['/w/b'],
    })
  })

  it('takes none for a folder that has a baseline in others', async () => {
    keepBaseline('s1', {
      folder: '/w/a',
      tree: 'aaa',
      others: { '/w/b': { folder: '/w/b', tree: OTHER, head: 'dev' } },
    })
    const asked: string[] = []
    expect(await showFolder(at({}, asked), 's1', '/w/b')).toBeNull()
    expect(asked).toEqual([])
    expect(baselineOf('s1')?.others?.['/w/b']).toEqual({ folder: '/w/b', tree: OTHER, head: 'dev' })
    expect(baselineOf('s1')?.shown).toEqual(['/w/b'])
  })

  it('refuses the current folder, a shown one and one outside a repository, and says why', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa', shown: ['/w/b'] })
    const before = baselineOf('s1')
    expect(await showFolder(at({}), 's1', '/w/a')).toMatch(/folder this session is in/)
    expect(await showFolder(at({}), 's1', '/w/b')).toMatch(/shown already/)
    expect(await showFolder(at({ '/plain': null }), 's1', '/plain')).toMatch(
      /not in a git repository/,
    )
    expect(await showFolder(at({}), 's1', '  ')).toMatch(/Type the path/)
    expect(baselineOf('s1')).toEqual(before)
  })

  it('stops showing a folder and keeps its baseline', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa' })
    await showFolder(at({}), 's1', '/w/b')
    await showFolder(at({}), 's1', '/w/c')
    hideFolder('s1', '/w/b')
    expect(baselineOf('s1')?.shown).toEqual(['/w/c'])
    expect(baselineOf('s1')?.others?.['/w/b']).toMatchObject({ tree: TREE })
    hideFolder('s1', '/w/c')
    expect(baselineOf('s1')?.shown).toBeUndefined()
  })

  it('keeps a snapshot for each position of a shown folder, and leaves the current one alone', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa', head: 'main' })
    await showFolder(at({ '/w/b': TREE }), 's1', '/w/b')
    const asked: string[] = []
    await followOtherHead(at({ '/w/b': OTHER }, asked, 'dev'), 's1', '/w/b', 'dev')
    expect(baselineOf('s1')?.others?.['/w/b']).toEqual({
      folder: '/w/b',
      tree: OTHER,
      mergeBase: commitOf(OTHER),
      head: 'dev',
      switched: true,
      kept: { main: { tree: TREE, mergeBase: commitOf(TREE), switched: false } },
    })
    await followOtherHead(at({ '/w/b': THIRD }, asked), 's1', '/w/b', 'main')
    expect(asked).toEqual(['/w/b'])
    expect(baselineOf('s1')?.others?.['/w/b']).toMatchObject({
      tree: TREE,
      mergeBase: commitOf(TREE),
      head: 'main',
    })
    expect(baselineOf('s1')).toMatchObject({ folder: '/w/a', tree: 'aaa', head: 'main' })
    expect(baselineOf('s1')?.shown).toEqual(['/w/b'])
  })

  it('keeps the shown folders when the current folder changes branch', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa', head: 'main' })
    await showFolder(at({}), 's1', '/w/b')
    await followHead(at({ '/w/a': OTHER }, [], 'dev'), 's1', 'dev')
    expect(baselineOf('s1')).toMatchObject({ tree: OTHER, head: 'dev', shown: ['/w/b'] })
    expect(baselineOf('s1')?.others?.['/w/b']).toMatchObject({ tree: TREE })
  })

  it('are kept through a fresh read of sessionStorage', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa' })
    await showFolder(at({}), 's1', '/w/b')
    const stored = JSON.parse(sessionStorage.getItem('synapse-desktop.change-baselines') ?? '{}')
    expect(stored.s1.shown).toEqual(['/w/b'])
    expect(stored.s1.others['/w/b']).toMatchObject({ folder: '/w/b', tree: TREE })
  })

  it('drops the folder the session moves to, and keeps the rest', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: 'aaa' })
    await showFolder(at({}), 's1', '/w/b')
    await showFolder(at({}), 's1', '/w/c')
    expect(await followFolder(at({}), 's1', '/w/b')).toBeNull()
    expect(baselineOf('s1')).toMatchObject({ folder: '/w/b', shown: ['/w/c'] })
    expect(baselineOf('s1')?.others?.['/w/a']).toEqual({ folder: '/w/a', tree: 'aaa' })
  })
})

describe('a stored baseline without a commit', () => {
  const OTHER = 'b'.repeat(40)

  // Answers each folder with the same tree and commit, at the position given.
  const at = (head: string, mergeBase: string | null = commitOf(OTHER), asked: string[] = []) => ({
    snapshotChanges: (folder: string) => {
      asked.push(folder)
      return Promise.resolve({ tree: OTHER, head, mergeBase })
    },
  })

  const stored = () =>
    JSON.parse(sessionStorage.getItem('synapse-desktop.change-baselines') ?? '{}').s1

  it('is given none at the start of a session, by its conversation or by its position', async () => {
    const asked: string[] = []
    keepBaseline('s1', { folder: '/w', tree: TREE, source: 'claude-1' })
    await ensureBaseline(at('main', commitOf(OTHER), asked), 's1', '/w')
    await followBaseline(at('main', commitOf(OTHER), asked), 's1', '/w', 'claude-1')
    await followHead(at('main', commitOf(OTHER), asked), 's1', 'main')
    expect(asked).toEqual([])
    expect(stored()).toEqual({ folder: '/w', tree: TREE, source: 'claude-1', head: 'main' })
  })

  it('stays without one after switching to another branch and back', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, head: 'main' })
    await followHead(at('dev'), 's1', 'dev')
    expect(stored()).toStrictEqual({
      folder: '/w',
      tree: OTHER,
      mergeBase: commitOf(OTHER),
      head: 'dev',
      switched: true,
      kept: { main: { tree: TREE, switched: false } },
    })
    await followHead(at('main'), 's1', 'main')
    expect(baselineOf('s1')?.mergeBase).toBeUndefined()
    expect(stored()).toStrictEqual({
      folder: '/w',
      tree: TREE,
      head: 'main',
      switched: false,
      kept: { dev: { tree: OTHER, mergeBase: commitOf(OTHER), switched: true } },
    })
  })

  it('does not lend a branch with no commit the one of the branch left', async () => {
    keepBaseline('s1', { folder: '/w', tree: TREE, mergeBase: commitOf(TREE), head: 'main' })
    await followHead(at('dev', null), 's1', 'dev')
    expect(baselineOf('s1')?.mergeBase).toBeNull()
    await followHead(at('main'), 's1', 'main')
    expect(baselineOf('s1')?.mergeBase).toBe(commitOf(TREE))
    await followHead(at('dev'), 's1', 'dev')
    expect(baselineOf('s1')?.mergeBase).toBeNull()
  })

  it('stays without one when its folder is left and come back to, or shown', async () => {
    keepBaseline('s1', { folder: '/w/a', tree: TREE, head: 'main' })
    expect(await followFolder(at('main'), 's1', '/w/b')).toBeNull()
    expect(baselineOf('s1')?.mergeBase).toBe(commitOf(OTHER))
    expect(await showFolder(at('main'), 's1', '/w/a')).toBeNull()
    expect(stored().others['/w/a']).toStrictEqual({ folder: '/w/a', tree: TREE, head: 'main' })
    expect(await followFolder(at('main'), 's1', '/w/a')).toBeNull()
    expect(stored().mergeBase).toBeUndefined()
    expect(stored().others['/w/b'].mergeBase).toBe(commitOf(OTHER))
  })
})
