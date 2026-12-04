import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { Snapshot } from '../../shared/changes.ts'
import { memoryStorage } from './memory-storage.ts'
import {
  followFolder,
  followHarnessFolder,
  followHead,
  hideFolder,
  keepSessionFolders,
  onSessionFoldersChange,
  sessionFoldersOf,
  showFolder,
  startSessionFolder,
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

describe('a session moved to a folder a person typed', () => {
  it('moves there, and knows the folders it has been in', async () => {
    keepSessionFolders('s1', { folder: '/w/a', head: 'main', source: 'claude-1' })
    const { transport, asked } = host('dev')
    expect(await followFolder(transport, 's1', ' /w/b ')).toBeNull()
    expect(asked).toStrictEqual([['/w/b']])
    expect(sessionFoldersOf('s1')).toEqual({
      folder: '/w/b',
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
      head: 'dev',
      source: 'codex-2',
      harness: 'Codex',
      known: ['/w/a'],
    })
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
