import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import {
  buildTree,
  detailsLine,
  detailsOf,
  idMatches,
  isGraphNodePath,
  linkifyWikilinks,
  listNoteDetails,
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
  groupHits,
  searchExact,
  searchGroups,
  searchNotes,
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
    const none = { id: null, status: null, updated: null }
    const tree = buildTree(
      [
        'tasks/p/B.md',
        'Index.md',
        'designs/p/Talk.md',
        'README.md',
        'tasks/p/A.md',
        'tasks/Loose.md',
        'zeta.md',
      ].map((path) => ({ path, details: none })),
    )
    expect(tree.folders.map((f) => f.name)).toEqual(['designs', 'tasks'])
    expect(tree.notes.map((n) => n.name)).toEqual(['Index', 'README', 'zeta'])
    const tasks = tree.folders[1]
    expect(tasks?.notes.map((n) => n.name)).toEqual(['Loose'])
    expect(tasks?.folders[0]).toMatchObject({ name: 'p', path: 'tasks/p' })
    expect(tasks?.folders[0]?.notes.map((n) => n.path)).toEqual(['tasks/p/A.md', 'tasks/p/B.md'])
  })

  describe('sorted', () => {
    const at = (updated: string | null) => ({ id: null, status: null, updated })
    const rows = [
      { path: 'n/Old.md', details: at('2026-12-01T10:00:00+01:00') },
      { path: 'n/Undated b.md', details: at(null) },
      { path: 'n/New.md', details: at('2026-12-20T10:00:00+01:00') },
      { path: 'n/Index.md', details: at(null) },
      { path: 'n/Undated a.md', details: at(null) },
      // The same moment as Old, written in another offset.
      { path: 'n/Also old.md', details: at('2026-12-01T11:00:00+02:00') },
      { path: 'n/Mid.md', details: at('2026-12-10T10:00:00+01:00') },
      { path: 'n/sub/Deep.md', details: at('2026-12-21T10:00:00+01:00') },
    ]
    const names = (descending: boolean, key: 'name' | 'updated') =>
      buildTree(rows, { key, descending }).folders[0]?.notes.map((n) => n.name)

    it('by update time put the newest first, then the undated by name, the index on top', () => {
      expect(names(true, 'updated')).toEqual([
        'Index',
        'New',
        'Mid',
        'Also old',
        'Old',
        'Undated a',
        'Undated b',
      ])
    })

    it('by update time the other way put the oldest first and keep the undated last', () => {
      expect(names(false, 'updated')).toEqual([
        'Index',
        'Also old',
        'Old',
        'Mid',
        'New',
        'Undated a',
        'Undated b',
      ])
    })

    it('by name go A to Z or Z to A, the index on top', () => {
      expect(names(false, 'name')).toEqual([
        'Index',
        'Also old',
        'Mid',
        'New',
        'Old',
        'Undated a',
        'Undated b',
      ])
      expect(names(true, 'name')).toEqual([
        'Index',
        'Undated b',
        'Undated a',
        'Old',
        'New',
        'Mid',
        'Also old',
      ])
    })

    it('keep the folders first and in name order whatever the sort', () => {
      const tree = buildTree(
        [
          { path: 'b/x.md', details: at('2026-12-01T10:00:00+01:00') },
          { path: 'a/y.md', details: at('2026-12-20T10:00:00+01:00') },
        ],
        { key: 'updated', descending: false },
      )
      expect(tree.folders.map((f) => f.name)).toEqual(['a', 'b'])
    })
  })

  it('keep the details of a note in the tree', () => {
    const details = { id: 'p-1', status: 'DONE', updated: '2026-12-01T10:00:00+01:00' }
    const tree = buildTree([{ path: 'tasks/p/A.md', details }])
    expect(tree.folders[0]?.folders[0]?.notes[0]).toEqual({
      name: 'A',
      path: 'tasks/p/A.md',
      details,
    })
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

  it('search groups put the exact matches in ranked order, and the rest of the ranked after', () => {
    const ranked = [
      { path: 'r1.md', score: 9 },
      { path: 'x2.md', score: 5 },
      { path: 'r2.md', score: 3 },
      { path: 'x1.md', score: 1 },
    ]
    expect(groupHits([], ['x1.md', 'b/zeta.md', 'x2.md', 'a/alpha.md'], ranked)).toEqual({
      id: [],
      exact: ['x2.md', 'x1.md', 'a/alpha.md', 'b/zeta.md'],
      related: ['r1.md', 'r2.md'],
      exactError: null,
      relatedError: null,
    })
    expect(groupHits([], [], ranked).exact).toEqual([])
  })

  it('search groups do not repeat a note of the id group in exact or related', () => {
    const ranked = [
      { path: 'i.md', score: 9 },
      { path: 'r.md', score: 3 },
    ]
    const groups = groupHits(['i.md'], ['i.md', 'x.md'], ranked)
    expect(groups.id).toEqual(['i.md'])
    expect(groups.exact).toEqual(['x.md'])
    expect(groups.related).toEqual(['r.md'])
  })

  it('search groups do not repeat a note of the exact group in related', () => {
    const ranked = [
      { path: 'x.md', score: 9 },
      { path: 'r.md', score: 3 },
    ]
    const groups = groupHits([], ['x.md'], ranked)
    expect(groups.exact).toEqual(['x.md'])
    expect(groups.related).toEqual(['r.md'])
  })

  const idRows = [
    { path: 'tasks/T.md', details: { id: 'synapse-001', status: null, updated: null } },
  ]

  it('search groups keep the id and related groups when the exact search fails', async () => {
    const { transport } = answering((args) =>
      args[0] === 'vault-search' ? { code: 2, stdout: '', stderr: 'bad rule' } : ok('a.md\t2\t1\n'),
    )
    expect(await searchGroups(transport, '001', idRows)).toEqual({
      id: ['tasks/T.md'],
      exact: [],
      related: ['a.md'],
      exactError: 'bad rule',
      relatedError: null,
    })
  })

  it('search groups keep the id and exact groups when the ranked search fails', async () => {
    const { transport } = answering((args) =>
      args[0] === 'vault-search' ? ok('x.md\tX\n') : { code: 2, stdout: '', stderr: 'no index' },
    )
    expect(await searchGroups(transport, '001', idRows)).toEqual({
      id: ['tasks/T.md'],
      exact: ['x.md'],
      related: [],
      exactError: null,
      relatedError: 'no index',
    })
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

describe('the details of a note', () => {
  const fields = (values: Record<string, unknown>) =>
    Object.fromEntries(Object.entries(values).map(([key, value]) => [`frontmatter.${key}`, value]))

  it('take the id from task_id before note_id without a schema, as the note page does', () => {
    expect(detailsOf(fields({ note_id: 'synapse-172', task_id: 'synapse-183' })).id).toBe(
      'synapse-183',
    )
    expect(detailsOf(fields({ note_id: 'synapse-172', task_id: null })).id).toBe('synapse-172')
  })

  it('take the id and the status from the fields the schema names', () => {
    const roles = new Map([
      ['meeting/v1', { idField: 'ref', status: { field: 'state' } }],
      ['vault-design-note/v1', { idField: 'note_id', status: { section: 'Status' } }],
    ])
    const meeting = {
      'frontmatter.schema': 'meeting/v1',
      'frontmatter.ref': 'mtg-004',
      'frontmatter.state': 'HELD',
      'frontmatter.status': 'ignored',
    }
    expect(detailsOf(meeting, roles)).toMatchObject({ id: 'mtg-004', status: 'HELD' })
    const design = { 'frontmatter.schema': 'vault-design-note/v1', 'frontmatter.note_id': 'p-1' }
    expect(detailsOf(design, roles, 'Ready')).toMatchObject({ id: 'p-1', status: 'Ready' })
    expect(detailsOf(design, roles, null).status).toBeNull()
  })

  it('have no status when it is a number or null, and no date when it does not parse', () => {
    expect(detailsOf(fields({ status: 3 })).status).toBeNull()
    expect(detailsOf(fields({ status: null })).status).toBeNull()
    expect(detailsOf(fields({ status: 'DONE' })).status).toBe('DONE')
    expect(detailsOf(fields({ updated: 'not a date' })).updated).toBeNull()
    expect(detailsOf(fields({ updated: '2026-12-21T15:09:59+01:00' })).updated).toBe(
      '2026-12-21T15:09:59+01:00',
    )
  })

  it('are all null for a row with nothing', () => {
    expect(detailsOf({})).toEqual({ id: null, status: null, updated: null })
  })

  it('are read in one search with the rule true when there are no schemas', async () => {
    const calls: { args: string[]; stdin: string | undefined }[] = []
    const transport = {
      cli: (_binary: string, args: string[], options?: { stdin?: string }) => {
        calls.push({ args, stdin: options?.stdin })
        if (args[0] === 'schema') return Promise.resolve(ok(JSON.stringify({ schemas: [] })))
        const rows = [
          {
            path: 'tasks/a.md',
            fields: { 'frontmatter.task_id': 'p-2', 'frontmatter.status': 'TODO' },
          },
        ]
        const stdout = JSON.stringify({
          format: 'synapse-vault-search/v1',
          sections: [{ id: 'search', title: 'search', rows }],
        })
        return Promise.resolve(ok(stdout))
      },
    } as unknown as Transport
    expect(await listNoteDetails(transport)).toEqual([
      { path: 'tasks/a.md', details: { id: 'p-2', status: 'TODO', updated: null } },
    ])
    expect(calls.filter((call) => call.args[0] === 'vault-search')).toEqual([
      {
        args: [
          'vault-search',
          '--fields',
          'frontmatter.schema,frontmatter.note_id,frontmatter.task_id,frontmatter.status,frontmatter.updated',
          '--format',
          'json',
        ],
        stdin: 'true',
      },
    ])
  })

  it("ask for the schemas' own fields, and for a status section only for its schemas", async () => {
    const listed = (id: string, idField: string, status: unknown) => ({
      id,
      source: 'vault',
      path: `/v/${id}.synapse`,
      notes: 1,
      reserved: false,
      overridden: false,
      id_field: idField,
      status,
      problem: null,
    })
    const searches: { fields: string; stdin: string | undefined }[] = []
    const transport = {
      cli: (_binary: string, args: string[], options?: { stdin?: string }) => {
        if (args[0] === 'schema') {
          const schemas = [
            listed('meeting/v1', 'ref', { field: 'state' }),
            listed('design/v1', 'note_id', { section: 'Status' }),
          ]
          return Promise.resolve(ok(JSON.stringify({ schemas })))
        }
        const fields = args[2] ?? ''
        searches.push({ fields, stdin: options?.stdin })
        const rows = fields.startsWith('body.')
          ? [{ path: 'd.md', fields: { 'body.sections.Status.text': '\nReady\n\nmore' } }]
          : [
              {
                path: 'm.md',
                fields: {
                  'frontmatter.schema': 'meeting/v1',
                  'frontmatter.ref': 'mtg-4',
                  'frontmatter.state': 'HELD',
                },
              },
              {
                path: 'd.md',
                fields: { 'frontmatter.schema': 'design/v1', 'frontmatter.note_id': 'p-1' },
              },
            ]
        const stdout = JSON.stringify({
          format: 'synapse-vault-search/v1',
          sections: [{ id: 'search', title: 'search', rows }],
        })
        return Promise.resolve(ok(stdout))
      },
    } as unknown as Transport
    expect(await listNoteDetails(transport)).toEqual([
      { path: 'm.md', details: { id: 'mtg-4', status: 'HELD', updated: null } },
      { path: 'd.md', details: { id: 'p-1', status: 'Ready', updated: null } },
    ])
    expect(searches).toContainEqual({
      fields:
        'frontmatter.schema,frontmatter.note_id,frontmatter.task_id,frontmatter.status,frontmatter.updated,frontmatter.ref,frontmatter.state',
      stdin: 'true',
    })
    expect(searches).toContainEqual({
      fields: 'body.sections.Status.text',
      stdin: JSON.stringify({ in: [{ var: 'frontmatter.schema' }, ['design/v1']] }),
    })
  })
})

describe('the details line', () => {
  const now = new Date('2026-12-21T12:00:00Z')
  const details = (id: string | null, status: string | null, updated: string | null) => ({
    id,
    status,
    updated,
  })

  it('joins id, status and the time since the update', () => {
    expect(detailsLine(details('synapse-172', 'DONE', '2026-12-18T12:00:00Z'), now)).toBe(
      'synapse-172 · DONE · 3 days ago',
    )
  })

  it('shows id and date only for a note without status', () => {
    expect(detailsLine(details('synapse-176', null, '2026-12-21T09:00:00Z'), now)).toBe(
      'synapse-176 · 3 hours ago',
    )
  })

  it('shows the status alone when it is the only detail', () => {
    expect(detailsLine(details(null, 'TODO', null), now)).toBe('TODO')
  })

  it('is null for a note without details', () => {
    expect(detailsLine(details(null, null, null), now)).toBeNull()
  })
})

describe('the id match', () => {
  const row = (path: string, id: string | null) => ({
    path,
    details: { id, status: null, updated: null },
  })

  it('finds a note by its id in any case and by its number alone', () => {
    const rows = [row('designs/Talk.md', 'synapse-035')]
    expect(idMatches(rows, 'synapse-035')).toEqual(['designs/Talk.md'])
    expect(idMatches(rows, 'SYNAPSE-035')).toEqual(['designs/Talk.md'])
    expect(idMatches(rows, '035')).toEqual(['designs/Talk.md'])
  })

  it('does not find a note by a number without its leading zero', () => {
    expect(idMatches([row('designs/Talk.md', 'synapse-035')], '35')).toEqual([])
  })

  it('lists the same number in two projects, sorted by id', () => {
    const rows = [row('s.md', 'synapse-035'), row('c.md', 'core-035')]
    expect(idMatches(rows, '035')).toEqual(['c.md', 's.md'])
  })

  it('puts an equal id before a suffix match', () => {
    const rows = [row('suffix.md', 'a-p-1'), row('equal.md', 'p-1')]
    expect(idMatches(rows, 'p-1')).toEqual(['equal.md', 'suffix.md'])
  })

  it('never matches a note without an id', () => {
    expect(idMatches([row('plain.md', null)], 'plain')).toEqual([])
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
