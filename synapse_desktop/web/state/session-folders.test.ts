import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { Snapshot } from '../../shared/changes.ts'
import { memoryStorage } from './memory-storage.ts'
import {
  changeShown,
  chooseRepository,
  chosenRepository,
  followFolder,
  followHarnessFolder,
  followHead,
  followShownHead,
  hideFolder,
  keepSessionFolders,
  onRepositoryChange,
  onSessionFoldersChange,
  sessionFoldersOf,
  showFolder,
  startSessionFolder,
  worksIn,
} from './session-folders.ts'

const TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

// A host that has HEAD at `head` in every folder but those named as outside a repository, and what
// it was asked.
function host(head = 'main', outside: string[] = []) {
  const asked: unknown[][] = []
  const transport = {
    snapshotChanges(...args: [folder: string]): Promise<Snapshot> {
      asked.push(args)
      return Promise.resolve(
        outside.includes(args[0])
          ? { tree: null, head: null, mergeBase: null }
          : { tree: TREE, head, mergeBase: null },
      )
    },
  }
  return { transport, asked }
}

beforeEach(() => {
  vi.stubGlobal('sessionStorage', memoryStorage())
  keepSessionFolders('s1', null)
  keepSessionFolders('s2', null)
})

afterEach(() => {
  vi.unstubAllGlobals()
})

describe('the folder of a session', () => {
  it('is taken once, and kept', () => {
    startSessionFolder('s1', '/work/widget')
    startSessionFolder('s1', '/work/gadget')
    expect(sessionFoldersOf('s1')).toEqual({ folder: '/work/widget', head: null })
  })

  it('is read again from sessionStorage', () => {
    startSessionFolder('s1', '/w/a')
    const stored = JSON.parse(sessionStorage.getItem('synapse-desktop.session-folders') ?? '{}')
    expect(stored.s1).toEqual({ folder: '/w/a', head: null })
  })

  it('tells those who listen when one is kept or dropped, until they stop', () => {
    let told = 0
    const stop = onSessionFoldersChange(() => (told += 1))
    keepSessionFolders('s1', { folder: '/a', head: null })
    keepSessionFolders('s1', null)
    stop()
    keepSessionFolders('s1', { folder: '/a', head: null })
    expect(told).toBe(2)
  })

  it('is the one a harness works in, once for each of its conversations', async () => {
    startSessionFolder('s1', '/home/me')
    followHarnessFolder('s1', '/home/me/widget', 'claude-1', 'Claude')
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/home/me/widget',
      head: null,
      source: 'claude-1',
      harness: 'Claude',
    })
    const { transport } = host()
    await followFolder(transport, 's1', '/w/typed')
    followHarnessFolder('s1', '/home/me/widget', 'claude-1', 'Claude')
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/typed')
    followHarnessFolder('s1', '/w/b', 'codex-2', 'Codex')
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/w/b',
      head: null,
      source: 'codex-2',
      harness: 'Codex',
    })
  })
})

describe('where HEAD is in the folder of a session', () => {
  it('is followed, and told only when it moves', () => {
    startSessionFolder('s1', '/w')
    let told = 0
    const stop = onSessionFoldersChange(() => (told += 1))
    followHead('s1', 'main')
    followHead('s1', 'main')
    followHead('s1', null)
    followHead('s2', 'main')
    stop()
    expect(sessionFoldersOf('s1')).toEqual({ folder: '/w', head: 'main' })
    expect(sessionFoldersOf('s2')).toBeNull()
    expect(told).toBe(1)
  })
})

describe('where HEAD is in a folder shown next to the current one', () => {
  it('is followed for each folder shown, and told only when it moves', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    await showFolder(transport, 's1', '/w/b')
    await showFolder(transport, 's1', '/w/c')
    let told = 0
    const stop = onSessionFoldersChange(() => (told += 1))
    followShownHead('s1', '/w/b', 'main')
    followShownHead('s1', '/w/b', 'main')
    followShownHead('s1', '/w/b', null)
    followShownHead('s1', '/w/c', 'fix/x')
    followShownHead('s1', '/w/d', 'main')
    stop()
    expect(sessionFoldersOf('s1')?.heads).toEqual({ '/w/b': 'main', '/w/c': 'fix/x' })
    expect(told).toBe(2)
  })

  it('is dropped with the folder, when it is removed, changed or moved to', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    for (const folder of ['/w/b', '/w/c', '/w/d']) {
      await showFolder(transport, 's1', folder)
      followShownHead('s1', folder, 'main')
    }
    hideFolder('s1', '/w/b')
    expect(await changeShown(transport, 's1', '/w/c', '/w/e')).toBeNull()
    expect(sessionFoldersOf('s1')?.heads).toEqual({ '/w/d': 'main' })
    expect(await followFolder(transport, 's1', '/w/d')).toBeNull()
    expect(sessionFoldersOf('s1')?.heads).toBeUndefined()
  })
})

describe('a session moved to a folder a person typed', () => {
  it('moves there, and knows the folders it has been in', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: 'main', source: 'claude-1' })
    const { transport, asked } = host('dev')
    expect(await followFolder(transport, 's1', ' /w/b ')).toBeNull()
    expect(asked).toStrictEqual([['/w/b']])
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/w/b',
      works: '/w/a',
      head: 'dev',
      source: 'claude-1',
      known: ['/w/a'],
    })
    expect(await followFolder(transport, 's1', '/w/a')).toBeNull()
    expect(sessionFoldersOf('s1')?.known).toEqual(['/w/b'])
  })

  it('keeps the harness the folder was taken from with its conversation', async () => {
    startSessionFolder('s1', '/home/me')
    followHarnessFolder('s1', '/w/a', 'codex-2', 'Codex')
    const { transport } = host('dev')
    expect(await followFolder(transport, 's1', '/w/b')).toBeNull()
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/w/b',
      works: '/w/a',
      head: 'dev',
      source: 'codex-2',
      harness: 'Codex',
      known: ['/w/a'],
    })
  })

  it('leaves its program where it works, until a harness works elsewhere', async () => {
    const works = () => worksIn(sessionFoldersOf('s1')!)
    startSessionFolder('s1', '/w/a')
    expect(works()).toBe('/w/a')
    const { transport } = host('dev')
    await followFolder(transport, 's1', '/w/b')
    await followFolder(transport, 's1', '/w/c')
    await showFolder(transport, 's1', '/w/d')
    followHead('s1', 'topic')
    expect(works()).toBe('/w/a')
    await followFolder(transport, 's1', '/w/a')
    expect(works()).toBe('/w/a')
    expect(sessionFoldersOf('s1')?.works).toBeUndefined()
    await followFolder(transport, 's1', '/w/b')
    followHarnessFolder('s1', '/w/e', 'codex-2', 'Codex')
    expect(works()).toBe('/w/e')
  })

  it('goes back to the folder its program works in, also when that is in no repository', async () => {
    const { transport } = host('main', ['/plain', '/other'])
    startSessionFolder('s1', '/plain')
    expect(await followFolder(transport, 's1', '/w/a')).toBeNull()
    expect(sessionFoldersOf('s1')?.works).toBe('/plain')
    expect(await followFolder(transport, 's1', '/other')).toMatch(/not in a git repository/)
    expect(await showFolder(transport, 's1', '/plain')).toMatch(/not in a git repository/)
    expect(await showFolder(transport, 's1', '/w/b')).toBeNull()
    expect(await changeShown(transport, 's1', '/w/b', '/plain')).toMatch(/not in a git repository/)
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/a')

    expect(await followFolder(transport, 's1', '/plain')).toBeNull()
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/plain',
      head: null,
      known: ['/w/b', '/w/a'],
      shown: ['/w/b'],
    })
    expect(sessionFoldersOf('s1')).not.toHaveProperty('works')
  })

  it('says why it did not move, and changes nothing', async () => {
    const { transport } = host('main', ['/plain'])
    expect(await followFolder(transport, 's1', '/w/a')).toMatch(/not known yet/)
    startSessionFolder('s1', '/w/a')
    expect(await followFolder(transport, 's1', '  ')).toMatch(/Type the path/)
    expect(await followFolder(transport, 's1', '/plain')).toMatch(/not in a git repository/)
    const refusing = { snapshotChanges: () => Promise.reject(new Error('the folder is not there')) }
    expect(await followFolder(refusing, 's1', '/gone')).toBe('the folder is not there')
    expect(await followFolder(transport, 's1', '/w/a')).toBeNull()
    expect(sessionFoldersOf('s1')).toEqual({ folder: '/w/a', head: null })
  })

  it('changes one folder at a time', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    const answers = await Promise.all([
      followFolder(transport, 's1', '/w/b'),
      followFolder(transport, 's1', '/w/c'),
    ])
    expect(answers).toEqual([null, 'The folder is being changed.'])
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/b')
  })

  it('stays where a harness took it meanwhile', async () => {
    startSessionFolder('s1', '/w/a')
    const transport = {
      snapshotChanges: () => {
        followHarnessFolder('s1', '/w/harness', 'codex-2', 'Codex')
        return Promise.resolve({ tree: TREE, head: 'main', mergeBase: null })
      },
    }
    expect(await followFolder(transport, 's1', '/w/b')).toMatch(/was changed meanwhile/)
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/harness')
  })
})

describe('the folders a session shows next to its current one', () => {
  it('are added in order, and known', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    expect(await showFolder(transport, 's1', ' /w/b ')).toBeNull()
    expect(await showFolder(transport, 's1', '/w/c')).toBeNull()
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/w/a',
      head: null,
      known: ['/w/b', '/w/c'],
      shown: ['/w/b', '/w/c'],
    })
  })

  it('refuses the current folder, a shown one and one outside a repository, and says why', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: 'main', shown: ['/w/b'] })
    const before = sessionFoldersOf('s1')
    const { transport } = host('main', ['/plain'])
    expect(await showFolder(transport, 's1', '/w/a')).toMatch(/folder shown already/)
    expect(await showFolder(transport, 's1', '/w/b')).toMatch(/shown already/)
    expect(await showFolder(transport, 's1', '/plain')).toMatch(/not in a git repository/)
    expect(await showFolder(transport, 's1', '  ')).toMatch(/Type the path/)
    expect(sessionFoldersOf('s1')).toEqual(before)
  })

  it('stops showing a folder, which stays known', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    await showFolder(transport, 's1', '/w/b')
    await showFolder(transport, 's1', '/w/c')
    hideFolder('s1', '/w/b')
    expect(sessionFoldersOf('s1')?.shown).toEqual(['/w/c'])
    expect(sessionFoldersOf('s1')?.known).toEqual(['/w/b', '/w/c'])
    hideFolder('s1', '/w/c')
    expect(sessionFoldersOf('s1')?.shown).toBeUndefined()
  })

  it('drops the folder the session moves to, and keeps the rest', async () => {
    startSessionFolder('s1', '/w/a')
    const { transport } = host()
    await showFolder(transport, 's1', '/w/b')
    await showFolder(transport, 's1', '/w/c')
    expect(await followFolder(transport, 's1', '/w/b')).toBeNull()
    expect(sessionFoldersOf('s1')).toMatchObject({
      folder: '/w/b',
      known: ['/w/c', '/w/a'],
      shown: ['/w/c'],
    })
  })
})

describe('a folder added next to the current one, changed', () => {
  it('keeps its place in the list, and the one it leaves stays known', async () => {
    keepSessionFolders('s1', {
      folder: '/w/a',
      head: 'main',
      known: ['/w/b', '/w/c'],
      shown: ['/w/b', '/w/c'],
    })
    const { transport, asked } = host('dev')
    expect(await changeShown(transport, 's1', '/w/b', ' /w/d ')).toBeNull()
    expect(asked).toStrictEqual([['/w/d']])
    expect(sessionFoldersOf('s1')).toStrictEqual({
      folder: '/w/a',
      head: 'main',
      known: ['/w/b', '/w/c', '/w/d'],
      shown: ['/w/d', '/w/c'],
    })
  })

  it('stays chosen if it was, and another that was chosen stays so', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: null, shown: ['/w/b', '/w/c'], git: '/w/b' })
    const { transport } = host()
    expect(await changeShown(transport, 's1', '/w/b', '/w/d')).toBeNull()
    expect(sessionFoldersOf('s1')?.git).toBe('/w/d')
    expect(await changeShown(transport, 's1', '/w/c', '/w/e')).toBeNull()
    expect(sessionFoldersOf('s1')?.git).toBe('/w/d')
  })

  it('is refused as adding one is, and changes nothing', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: null, shown: ['/w/b', '/w/c'], git: '/w/b' })
    const before = sessionFoldersOf('s1')
    const { transport } = host('main', ['/plain'])
    expect(await changeShown(transport, 's1', '/w/b', '/w/a')).toMatch(/folder shown already/)
    expect(await changeShown(transport, 's1', '/w/b', '/w/c')).toMatch(/shown already/)
    expect(await changeShown(transport, 's1', '/w/b', '/plain')).toMatch(/not in a git repository/)
    expect(await changeShown(transport, 's1', '/w/b', '  ')).toMatch(/Type the path/)
    expect(await changeShown(transport, 's1', '/w/x', '/w/d')).toMatch(/no longer shown/)
    expect(await changeShown(transport, 's1', '/w/b', '/w/b')).toBeNull()
    expect(sessionFoldersOf('s1')).toEqual(before)
  })

  it('is not brought back when it was removed meanwhile', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: null, shown: ['/w/b'] })
    const transport = {
      snapshotChanges: () => {
        hideFolder('s1', '/w/b')
        return Promise.resolve({ tree: TREE, head: 'main', mergeBase: null })
      },
    }
    expect(await changeShown(transport, 's1', '/w/b', '/w/d')).toMatch(/no longer shown/)
    expect(sessionFoldersOf('s1')).toStrictEqual({ folder: '/w/a', head: null })
  })
})

describe('the repository the Git tab shows', () => {
  const start = { folder: '/w/a', head: null, shown: ['/w/b', '/w/c'] }

  it('is chosen among those shown, and is the session folder until then', () => {
    keepSessionFolders('s1', start)
    expect(sessionFoldersOf('s1')?.git).toBeUndefined()
    chooseRepository('s1', '/w/c')
    expect(sessionFoldersOf('s1')?.git).toBe('/w/c')
    chooseRepository('s1', '/w/elsewhere')
    expect(sessionFoldersOf('s1')?.git).toBe('/w/c')
    chooseRepository('s1', '/w/a')
    expect(sessionFoldersOf('s1')).toStrictEqual(start)
    chooseRepository('s2', '/w/a')
    expect(sessionFoldersOf('s2')).toBeNull()
  })

  it('has the session folder until an added one is chosen', () => {
    expect(chosenRepository(start)).toBe('/w/a')
    expect(chosenRepository({ ...start, git: '/w/c' })).toBe('/w/c')
  })

  it('is kept for each session or run, and told to those who listen when it changes', () => {
    keepSessionFolders('s1', start)
    keepSessionFolders('s2', start)
    let told = 0
    const stop = onSessionFoldersChange(() => (told += 1))
    chooseRepository('s1', '/w/a')
    chooseRepository('s1', '/w/b')
    chooseRepository('s1', '/w/b')
    stop()
    expect(told).toBe(1)
    expect(sessionFoldersOf('s2')?.git).toBeUndefined()
    const stored = JSON.parse(sessionStorage.getItem('synapse-desktop.session-folders') ?? '{}')
    expect(stored.s1.git).toBe('/w/b')
  })

  it('goes back to the session folder when the chosen one is removed', () => {
    keepSessionFolders('s1', start)
    chooseRepository('s1', '/w/b')
    hideFolder('s1', '/w/c')
    expect(sessionFoldersOf('s1')?.git).toBe('/w/b')
    hideFolder('s1', '/w/b')
    expect(sessionFoldersOf('s1')).toStrictEqual({ folder: '/w/a', head: null })
  })

  it('stays when more folders are added', async () => {
    keepSessionFolders('s1', { ...start, git: '/w/b' })
    const { transport } = host()
    await showFolder(transport, 's1', '/w/d')
    expect(sessionFoldersOf('s1')?.git).toBe('/w/b')
  })

  it('stays when the session folder moves, unless it moves to the chosen one', async () => {
    keepSessionFolders('s1', start)
    const { transport } = host()
    await followFolder(transport, 's1', '/w/d')
    expect(sessionFoldersOf('s1')?.git).toBeUndefined()
    chooseRepository('s1', '/w/b')
    await followFolder(transport, 's1', '/w/e')
    expect(sessionFoldersOf('s1')?.git).toBe('/w/b')
    await followFolder(transport, 's1', '/w/b')
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/b')
    expect(sessionFoldersOf('s1')?.git).toBeUndefined()
  })
})

describe('the Git tab going to another repository', () => {
  const start = { folder: '/w/a', head: null, shown: ['/w/b', '/w/c'] }
  let told: string[] = []
  let stop = () => {}

  beforeEach(() => {
    keepSessionFolders('s1', start)
    told = []
    stop = onRepositoryChange((session) => told.push(session))
  })

  afterEach(() => stop())

  it('is told when another is chosen, and when the chosen one is changed or removed', async () => {
    const { transport } = host()
    chooseRepository('s1', '/w/b')
    expect(told).toEqual(['s1'])
    await changeShown(transport, 's1', '/w/b', '/w/d')
    expect(told).toEqual(['s1', 's1'])
    hideFolder('s1', '/w/d')
    expect(told).toEqual(['s1', 's1', 's1'])
  })

  it('is told when the session folder moves while it is the chosen one', async () => {
    const { transport } = host()
    await followFolder(transport, 's1', '/w/d')
    expect(told).toEqual(['s1'])
  })

  it('is not told when the chosen added one stays', async () => {
    const { transport } = host('dev')
    chooseRepository('s1', '/w/b')
    told = []
    await followFolder(transport, 's1', '/w/d')
    await changeShown(transport, 's1', '/w/c', '/w/e')
    hideFolder('s1', '/w/e')
    await showFolder(transport, 's1', '/w/f')
    followHead('s1', 'topic')
    await followFolder(transport, 's1', '/w/b')
    expect(sessionFoldersOf('s1')?.folder).toBe('/w/b')
    expect(told).toEqual([])
  })

  it('is told when a harness drops the chosen added one', () => {
    chooseRepository('s1', '/w/b')
    told = []
    followHarnessFolder('s1', '/w/a', 'claude-1', 'Claude')
    expect(told).toEqual(['s1'])
  })

  it('is told when a harness moves the session folder, and not when it works in the same one', () => {
    followHarnessFolder('s1', '/w/a', 'claude-1', 'Claude')
    expect(told).toEqual([])
    followHarnessFolder('s1', '/w/harness', 'codex-2', 'Codex')
    expect(told).toEqual(['s1'])
  })

  it('is not told of folders first kept or dropped, nor after the listener stops', () => {
    startSessionFolder('s2', '/w/a')
    keepSessionFolders('s2', null)
    expect(told).toEqual([])
    stop()
    chooseRepository('s1', '/w/b')
    expect(told).toEqual([])
  })
})
