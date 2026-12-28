import { describe, expect, it } from 'vitest'
import type { FolderChanges, Snapshot } from '../../shared/changes.ts'
import { folderGroups } from './folder-groups.ts'

const TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

// A host where only these folders are in a repository, each with one new file and HEAD as given,
// and what it was told of HEAD.
function host(heads: Record<string, string>) {
  const told: [string, string | null][] = []
  const transport = {
    snapshotChanges(folder: string): Promise<Snapshot> {
      const head = heads[folder]
      return Promise.resolve(head === undefined ? { tree: null, head: null } : { tree: TREE, head })
    },
    diffChanges(folder: string): Promise<FolderChanges> {
      const head = heads[folder] ?? null
      const added = [{ path: `${folder.slice(1)}.txt`, lines: 1 }]
      return Promise.resolve({ repository: head !== null, patch: '', added, head })
    },
  }
  const onHead = (folder: string, head: string | null) => void told.push([folder, head])
  return { transport, told, onHead }
}

describe('the changes of the folders shown', () => {
  it('are those of the own folder when none was added', async () => {
    const { transport, onHead } = host({ '/widget': 'main' })
    const groups = await folderGroups(transport, { folder: '/widget', head: null }, onHead)
    expect(groups).toHaveLength(1)
    expect(groups[0]).toMatchObject({
      id: '/widget',
      folder: '/widget',
      set: { files: [{ path: 'widget.txt' }] },
      origin: { folder: '/widget', before: TREE },
    })
  })

  it('are the own folder first, then the added ones in their order, with where HEAD is told', async () => {
    const { transport, told, onHead } = host({
      '/gadget': 'topic',
      '/widget': 'main',
      '/bolt': 'b',
    })
    const folders = { folder: '/widget', head: null, shown: ['/gadget', '/bolt'] }
    const groups = await folderGroups(transport, folders, onHead)
    expect(groups.map((g) => g.folder)).toEqual(['/widget', '/gadget', '/bolt'])
    expect(told).toEqual([
      ['/widget', 'main'],
      ['/gadget', 'topic'],
      ['/bolt', 'b'],
    ])
  })

  it('are those of an added repository when the own folder is in none', async () => {
    const { transport, told, onHead } = host({ '/gadget': 'topic' })
    const folders = { folder: '/plain', head: null, shown: ['/gadget'] }
    const groups = await folderGroups(transport, folders, onHead)
    expect(groups.map((g) => g.folder)).toEqual(['/gadget'])
    expect(told).toEqual([['/gadget', 'topic']])
  })

  it('are none when no folder is in a repository', async () => {
    const { transport, told, onHead } = host({})
    const folders = { folder: '/plain', head: null, shown: ['/other'] }
    expect(await folderGroups(transport, folders, onHead)).toEqual([])
    expect(told).toEqual([])
  })

  it('leave out an added folder that is no longer in a repository', async () => {
    const { transport, onHead } = host({ '/widget': 'main', '/bolt': 'b' })
    const folders = { folder: '/widget', head: null, shown: ['/gadget', '/bolt'] }
    const groups = await folderGroups(transport, folders, onHead)
    expect(groups.map((g) => g.folder)).toEqual(['/widget', '/bolt'])
  })
})
