import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import {
  buildTree,
  isGraphNodePath,
  linkifyWikilinks,
  listNotes,
  nameIndex,
  noteBacklinks,
  noteLinks,
  notesWithId,
  parseHits,
  parseNote,
  recentlyUpdated,
  updatedNotes,
  readNote,
  resolveLink,
  searchExact,
  searchNotes,
  searchTiered,
  tierHits,
  titleOf,
  wikilinkTarget,
  withoutTitleHeading,
} from './notes.ts'

function answering(answer: (args: string[]) => CliResult): {
  transport: Transport
  seen: string[][]
} {
  const seen: string[][] = []
  const transport = {
    cli: (_binary: string, args: string[]) => {
      seen.push(args)
      return Promise.resolve(answer(args))
    },
  } as unknown as Transport
  return { transport, seen }
}

const ok = (stdout: string): CliResult => ({ code: 0, stdout, stderr: '' })

describe('names and the tree', () => {
  it('name a note by its file without .md', () => {
    expect(titleOf('designs/p/Talk.md')).toBe('Talk')
    expect(titleOf('Index.md')).toBe('Index')
    expect(titleOf('designs/p/no extension')).toBe('no extension')
  })

  it('make folders of folders, sorted, folders first and the index before the notes', () => {
    const tree = buildTree([
      'tasks/p/B.md',
      'Index.md',
      'designs/p/Talk.md',
      'README.md',
      'tasks/p/A.md',
      'tasks/Loose.md',
      'zeta.md',
    ])
    expect(tree.folders.map((f) => f.name)).toEqual(['designs', 'tasks'])
    expect(tree.notes.map((n) => n.name)).toEqual(['Index', 'README', 'zeta'])
    const tasks = tree.folders[1]
    expect(tasks?.notes.map((n) => n.name)).toEqual(['Loose'])
    expect(tasks?.folders[0]).toMatchObject({ name: 'p', path: 'tasks/p' })
    expect(tasks?.folders[0]?.notes.map((n) => n.path)).toEqual(['tasks/p/A.md', 'tasks/p/B.md'])
  })
})

describe('reading from the vault', () => {
  it('lists the notes, one path to a line', async () => {
    const { transport, seen } = answering(() => ok('a.md\nb/c.md\n'))
    expect(await listNotes(transport)).toEqual(['a.md', 'b/c.md'])
    expect(seen[0]).toEqual(['vault-list'])
  })

  it('searches, best first, and skips rows that are not hits', async () => {
    expect(parseHits('a.md\t2.5\t1,2\nbad row\nb.md\t7\t3\n')).toEqual([
      { path: 'a.md', score: 2.5 },
      { path: 'b.md', score: 7 },
    ])
    const { transport, seen } = answering(() => ok('a.md\t2.5\t1\nb.md\t7\t3\n'))
    expect((await searchNotes(transport, 'two words')).map((h) => h.path)).toEqual(['b.md', 'a.md'])
    expect(seen[0]).toEqual(['vault-search-text', 'two words'])
  })

  it('searches for the exact text with a rule on standard input', async () => {
    const stdins: (string | undefined)[] = []
    const transport = {
      cli: (_binary: string, args: string[], options?: { stdin?: string }) => {
        stdins.push(options?.stdin)
        expect(args).toEqual(['vault-search', '--fields', 'title'])
        return Promise.resolve(ok('work/A.md\tA\ntasks/B.md\tnull\n'))
      },
    } as unknown as Transport
    expect(await searchExact(transport, 'note-"002"')).toEqual(['work/A.md', 'tasks/B.md'])
    // The query is a JSON string in the rule, so quotes in it cannot change the rule.
    expect(JSON.parse(stdins[0] ?? '')).toEqual({ in: ['note-"002"', { var: 'content' }] })
  })

  it('puts the exact matches first, in ranked order, and the rest of the ranked after', () => {
    const ranked = [
      { path: 'r1.md', score: 9 },
      { path: 'x2.md', score: 5 },
      { path: 'r2.md', score: 3 },
      { path: 'x1.md', score: 1 },
    ]
    expect(tierHits(['x1.md', 'b/zeta.md', 'x2.md', 'a/alpha.md'], ranked)).toEqual({
      exact: ['x2.md', 'x1.md', 'a/alpha.md', 'b/zeta.md'],
      related: ['r1.md', 'r2.md'],
    })
    expect(tierHits([], ranked).exact).toEqual([])
  })

  it('still shows the ranked results when the exact search fails', async () => {
    const { transport } = answering((args) =>
      args[0] === 'vault-search' ? { code: 2, stdout: '', stderr: 'no' } : ok('a.md\t2\t1\n'),
    )
    expect(await searchTiered(transport, 'words')).toEqual({ exact: [], related: ['a.md'] })
  })

  it('reads the links of a note and the notes that link to it', async () => {
    const { transport } = answering((args) =>
      ok(args[0] === 'vault-links' ? 'x.md\ny.md\n' : 'z.md\t3\nw.md\n'),
    )
    expect(await noteLinks(transport, 'a.md')).toEqual(['x.md', 'y.md'])
    expect(await noteBacklinks(transport, 'a.md')).toEqual([
      { path: 'z.md', count: 3 },
      { path: 'w.md', count: 1 },
    ])
  })

  it('fail with the reason when the program does', async () => {
    const { transport } = answering(() => ({
      code: 1,
      stdout: '',
      stderr: 'synapse-vault: no vault\n',
    }))
    await expect(listNotes(transport)).rejects.toThrow('no vault')
    await expect(readNote(transport, 'a.md')).rejects.toThrow('no vault')
  })
})

describe('a note', () => {
  it('has its frontmatter and body apart, and takes its title from the frontmatter', () => {
    const note = parseNote(
      'tasks/p/Work.md',
      '---\ntitle: "A real title"\ntags:\n  - a\n  - b\nstatus: DONE\n---\n# Heading\n\nText\n',
    )
    expect(note.title).toBe('A real title')
    expect(note.frontmatter).toMatchObject({ status: 'DONE', tags: ['a', 'b'] })
    expect(note.body).toBe('# Heading\n\nText\n')
  })

  it('is all body, titled by its file, without frontmatter or with some that does not parse', () => {
    expect(parseNote('x/Plain.md', 'just text')).toMatchObject({
      title: 'Plain',
      frontmatter: null,
      body: 'just text',
    })
    const broken = parseNote('x/Broken.md', '---\nkey: [unclosed\n---\nbody')
    expect(broken.frontmatter).toBeNull()
    expect(broken.body).toContain('key: [unclosed')
    expect(parseNote('x/List.md', '---\n- a\n- b\n---\nbody').frontmatter).toBeNull()
  })

  it('is read with vault-read', async () => {
    const { transport, seen } = answering(() => ok('---\ntitle: T\n---\nbody\n'))
    expect((await readNote(transport, 'a/T.md')).title).toBe('T')
    expect(seen[0]).toEqual(['vault-read', 'a/T.md'])
  })
})

describe('wikilinks', () => {
  it('become links to the target, with their alias or name as the text, outside code', () => {
    expect(
      linkifyWikilinks('see [[Talk]] and [[Work|the work]] and [[Page#Part]] and [[A#B|c]]'),
    ).toBe(
      'see [Talk](wikilink:Talk) and [the work](wikilink:Work) and [Page](wikilink:Page) and [c](wikilink:A)',
    )
    expect(linkifyWikilinks('`[[Kept]]` and\n```\n[[Fenced]]\n```\nand [[Open]]')).toBe(
      '`[[Kept]]` and\n```\n[[Fenced]]\n```\nand [Open](wikilink:Open)',
    )
    expect(linkifyWikilinks('a name with a space [[Two Words]]')).toContain('wikilink:Two%20Words')
  })

  it('are read back from the link they became', () => {
    expect(wikilinkTarget('wikilink:Two%20Words')).toBe('Two Words')
    expect(wikilinkTarget('https://example.com')).toBeNull()
  })

  it('resolve to the note of that name, the one the note links to when two have it', () => {
    const index = nameIndex(['a/Same.md', 'b/Same.md', 'c/Other.md'])
    expect(resolveLink(index, 'Other', new Set())).toBe('c/Other.md')
    expect(resolveLink(index, 'Same', new Set())).toBe('a/Same.md')
    expect(resolveLink(index, 'Same', new Set(['b/Same.md']))).toBe('b/Same.md')
    expect(resolveLink(index, 'folder/Other.md', new Set())).toBe('c/Other.md')
    expect(resolveLink(index, 'Missing', new Set())).toBeNull()
  })
})

describe('the title heading', () => {
  it('is left out of the body when it says what the title says', () => {
    expect(withoutTitleHeading('# Talk\n\n## Status\nx\n', ['Talk'])).toBe('## Status\nx\n')
    expect(withoutTitleHeading('\n# Talk  \ntext', ['Other', 'Talk'])).toBe('text')
    expect(withoutTitleHeading('# Talk\n', ['Talk'])).toBe('')
  })

  it('is kept when it says something else, is not the first line or is a lower heading', () => {
    expect(withoutTitleHeading('# Another\n\ntext', ['Talk'])).toBe('# Another\n\ntext')
    expect(withoutTitleHeading('text\n# Talk\n', ['Talk'])).toBe('text\n# Talk\n')
    expect(withoutTitleHeading('## Talk\ntext', ['Talk'])).toBe('## Talk\ntext')
  })
})

describe('the notes updated last', () => {
  const row = (path: string, title: unknown, updated: unknown) => ({
    path,
    fields: { 'frontmatter.title': title, 'frontmatter.updated': updated },
  })
  const sections = [
    {
      id: 'Recently_Updated',
      title: 'Recently_Updated',
      rows: [
        row('b.md', 'B', '2026-11-07T10:00:00+01:00'),
        row('c.md', null, '2026-11-05T10:00:00+01:00'),
        row('d.md', 'D', 'not a date'),
        row('a.md', 'A', '2026-11-01T10:00:00+01:00'),
        row('e.md', 'E', null),
      ],
    },
  ]

  it('are in the order of the view, titled by the file when they have no title, with no bad dates', () => {
    expect(updatedNotes(sections, 10)).toEqual([
      { path: 'b.md', title: 'B', updated: '2026-11-07T10:00:00+01:00' },
      { path: 'c.md', title: 'c', updated: '2026-11-05T10:00:00+01:00' },
      { path: 'a.md', title: 'A', updated: '2026-11-01T10:00:00+01:00' },
    ])
    expect(updatedNotes(sections, 2).map((n) => n.path)).toEqual(['b.md', 'c.md'])
  })

  it('are read from the shipped view Recently_Updated', async () => {
    let seen: string[] | null = null
    const transport = {
      cli: (_binary: string, args: string[]) => {
        seen = args
        const stdout = JSON.stringify({ format: 'synapse-vault-search/v1', sections })
        return Promise.resolve({ code: 0, stdout, stderr: '' })
      },
    } as unknown as Transport
    expect((await recentlyUpdated(transport, 1))[0]?.path).toBe('b.md')
    expect(seen).toEqual(['vault-search', '--view', 'Recently_Updated', '--format', 'json'])
    const failing = {
      cli: () =>
        Promise.resolve({ code: 1, stdout: '', stderr: 'synapse-vault-search: no vault\n' }),
    } as unknown as Transport
    await expect(recentlyUpdated(failing, 5)).rejects.toThrow('no vault')
  })
})

describe('the nodes of a code graph', () => {
  it('are told from the other notes by their folder', () => {
    expect(isGraphNodePath('synapse/widget@main/Rendering.md')).toBe(true)
    expect(isGraphNodePath('synapse/emacs-config@main/Index.md')).toBe(true)
    expect(isGraphNodePath('synapse-notes/A.md')).toBe(false)
    expect(isGraphNodePath('designs/synapse/A design.md')).toBe(false)
    expect(isGraphNodePath('Index.md')).toBe(false)
  })
})

describe('the notes with an id', () => {
  const ROLES = new Map([
    ['meeting-note/v1', { idField: 'meeting_id', status: null }],
    ['vault-task-note/v1', { idField: 'task_id', status: { field: 'status' } }],
    ['vault-note/v1', { idField: null, status: null }],
  ])

  it('look for it in every Id field of a schema, and in note_id and task_id', async () => {
    const stdins: (string | undefined)[] = []
    const seen: string[][] = []
    const transport = {
      cli: (_binary: string, args: string[], options?: { stdin?: string }) => {
        seen.push(args)
        stdins.push(options?.stdin)
        return Promise.resolve(ok('meetings/m.md\tnull\tnull\tmt-7\n'))
      },
    } as unknown as Transport
    expect(await notesWithId(transport, 'mt-7', ROLES)).toEqual(['meetings/m.md'])
    const fields = ['frontmatter.note_id', 'frontmatter.task_id', 'frontmatter.meeting_id']
    expect(seen).toEqual([['vault-search', '--fields', fields.join(',')]])
    expect(JSON.parse(stdins[0] ?? '')).toEqual({
      or: fields.map((field) => ({ '==': [{ var: field }, 'mt-7'] })),
    })
  })

  it('look in note_id and task_id alone without the roles', async () => {
    const { transport, seen } = answering(() => ok(''))
    expect(await notesWithId(transport, 'sb-1')).toEqual([])
    expect(seen).toEqual([['vault-search', '--fields', 'frontmatter.note_id,frontmatter.task_id']])
  })
})
