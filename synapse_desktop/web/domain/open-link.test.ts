import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import { resolveAppLink } from './open-link.ts'

const ok = (stdout: string): CliResult => ({ code: 0, stdout, stderr: '' })

const DEFINITIONS = JSON.stringify({
  format: 'synapse-pipeline-definitions/v1',
  definitions: [
    { kind: 'pipeline', name: 'Develop_Feature', file: '/defs/Develop_Feature.synapse' },
    { kind: 'agent', name: 'Reviewer', file: '/defs/Reviewer.synapse' },
  ],
  problems: [],
})

interface FakeNote {
  path: string
  note_id?: string
  task_id?: string
}

// The second name is written with the accent as a character of its own.
const NOTES: FakeNote[] = [
  { path: 'designs/a b.md', note_id: 'demo-001' },
  { path: 'designs/Cafe\u0301.md' },
  { path: 'tasks/b.md', task_id: 'demo-002' },
  { path: 'tasks/twice.md', task_id: 'demo-003' },
  { path: 'work/twice.md', note_id: 'demo-003' },
  { path: 'demo-004.md' },
  { path: 'designs/c.md', note_id: 'two-part-005' },
]

// Answers the search only for the rule on both id fields, as the vault would.
function searchIds(stdin: string | undefined): CliResult {
  const rule = JSON.parse(stdin ?? '') as { or: { '==': [{ var: string }, string] }[] }
  expect(rule.or.map((part) => part['=='][0].var)).toEqual([
    'frontmatter.note_id',
    'frontmatter.task_id',
  ])
  const id = rule.or[0]?.['=='][1]
  const rows = NOTES.filter((note) => note.note_id === id || note.task_id === id)
  return ok(rows.map((n) => `${n.path}\t${n.note_id ?? 'null'}\t${n.task_id ?? 'null'}\n`).join(''))
}

const definition = (id: string) => ({ id, description: '', shipped: true, file: `/s/${id}` })
const DEFINED: Record<'--views' | '--reports', string> = {
  '--views': JSON.stringify({
    format: 'synapse-vault-search-definitions/v1',
    views: [{ ...definition('Ready_Without_Task'), fields: [] }],
  }),
  '--reports': JSON.stringify({
    format: 'synapse-vault-search-definitions/v1',
    reports: [{ ...definition('Vault_Health'), sections: [] }],
  }),
}

const SCHEMAS = JSON.stringify({
  schemas: [
    {
      id: 'vault-task-note/v1',
      source: 'package',
      path: '/p/vault-task-note/v1.synapse',
      notes: 1,
      reserved: false,
      overridden: false,
      id_field: 'task_id',
      status: { field: 'status' },
      problem: null,
    },
  ],
})

const DOC_MAP = [
  'heading\ta b',
  'heading\ta b::Approach',
  'heading\ta b::Approach::Alternatives considered',
  'frontmatter\tnote_id',
].join('\n')

function world(recordsDir: string | null = '/runs'): Transport {
  return fakeTransport({
    paths: { definitionDirs: [], recordsDir },
    files: { '/runs/exec-1/events.jsonl': '', '/runs/stray': '' },
    cli: (_binary, args, options) => {
      switch (args[0]) {
        case 'definitions':
          return ok(DEFINITIONS)
        case 'vault-list':
          return ok(NOTES.map((note) => `${note.path}\n`).join(''))
        case 'vault-search':
          if (args[1] === '--views' || args[1] === '--reports') return ok(DEFINED[args[1]])
          expect(args).toEqual([
            'vault-search',
            '--fields',
            'frontmatter.note_id,frontmatter.task_id',
          ])
          return searchIds(options?.stdin)
        case 'vault-doc-map':
          return ok(DOC_MAP)
        case 'schema':
          expect(args).toEqual(['schema', 'list', '--json'])
          return ok(SCHEMAS)
        default:
          throw new Error(`not expected: ${args.join(' ')}`)
      }
    },
  })
}

const note = (path: string) => ({ kind: 'show', page: { kind: 'note', path } })
const problem = (message: string) => ({ kind: 'problem', message })

describe('a link to a pipeline', () => {
  it('shows the page of its definition', async () => {
    expect(await resolveAppLink(world(), 'synapse://pipeline/Develop_Feature')).toEqual({
      kind: 'show',
      page: {
        kind: 'definition',
        definition: 'pipeline',
        name: 'Develop_Feature',
        path: '/defs/Develop_Feature.synapse',
      },
    })
  })

  it('says when there is none, also when the name is an agent', async () => {
    expect(await resolveAppLink(world(), 'synapse://pipeline/Missing')).toEqual(
      problem('There is no pipeline Missing.'),
    )
    expect(await resolveAppLink(world(), 'synapse://pipeline/Reviewer')).toEqual(
      problem('There is no pipeline Reviewer.'),
    )
  })
})

describe('a link for a run', () => {
  it('shows the page of its pipeline, with what fills in the run dialog', async () => {
    const link = 'synapse://run/Develop_Feature?input=%7B%22id%22%3A1%7D&name=Fix%20login'
    expect(await resolveAppLink(world(), link)).toEqual({
      kind: 'show',
      page: {
        kind: 'definition',
        definition: 'pipeline',
        name: 'Develop_Feature',
        path: '/defs/Develop_Feature.synapse',
      },
      run: { pipeline: 'Develop_Feature', prefill: { input: { id: 1 }, name: 'Fix login' } },
    })
  })

  it('says when there is no such pipeline', async () => {
    expect(await resolveAppLink(world(), 'synapse://run/Missing?name=a')).toEqual(
      problem('There is no pipeline Missing.'),
    )
  })
})

describe('a link to a run', () => {
  it('shows its page', async () => {
    expect(await resolveAppLink(world(), 'synapse://execution/exec-1')).toEqual({
      kind: 'show',
      page: { kind: 'execution', id: 'exec-1' },
    })
  })

  it('says when there is none, also for a file and without a folder of runs', async () => {
    expect(await resolveAppLink(world(), 'synapse://execution/exec-2')).toEqual(
      problem('There is no run exec-2.'),
    )
    expect(await resolveAppLink(world(), 'synapse://execution/stray')).toEqual(
      problem('There is no run stray.'),
    )
    expect(await resolveAppLink(world(null), 'synapse://execution/exec-1')).toEqual(
      problem('There is no run exec-1.'),
    )
    expect(await resolveAppLink(world('/not-made-yet'), 'synapse://execution/exec-1')).toEqual(
      problem('There is no run exec-1.'),
    )
  })
})

describe('a link to a note', () => {
  it('finds it by its note_id and by its task_id', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/demo-001')).toEqual(note('designs/a b.md'))
    expect(await resolveAppLink(world(), 'synapse://note/demo-002')).toEqual(note('tasks/b.md'))
  })

  it('finds it by an id whose prefix has a hyphen', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/two-part-005')).toEqual(
      note('designs/c.md'),
    )
  })

  it('finds it by its path, with and without .md', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/designs%2Fa%20b.md')).toEqual(
      note('designs/a b.md'),
    )
    expect(await resolveAppLink(world(), 'synapse://note/designs/a%20b')).toEqual(
      note('designs/a b.md'),
    )
  })

  it('finds a path whose accents are written another way, and has it as the vault does', async () => {
    const link = `synapse://note/${encodeURIComponent('designs/Caf\u00e9')}`
    expect(await resolveAppLink(world(), link)).toEqual(note('designs/Cafe\u0301.md'))
  })

  it('tries what looks like an id as a path when no note has the id', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/demo-004')).toEqual(note('demo-004.md'))
  })

  it('opens none of several notes with the id', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/demo-003')).toEqual(
      problem('2 notes have the id demo-003.'),
    )
  })

  it('says when there is none', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/demo-999')).toEqual(
      problem('There is no note demo-999.'),
    )
    expect(await resolveAppLink(world(), 'synapse://note/designs/none.md')).toEqual(
      problem('There is no note designs/none.md.'),
    )
  })
})

describe('a link that cannot be opened', () => {
  it('says what is wrong with it', async () => {
    expect(await resolveAppLink(world(), 'synapse://later/x')).toEqual(
      problem(
        'The app does not understand this link: it asks for "later", which the app does not know.',
      ),
    )
  })

  it('says why the lookup failed', async () => {
    const failing = fakeTransport({
      paths: { definitionDirs: [], recordsDir: null },
      files: {},
      cli: () => ({ code: 1, stdout: '', stderr: 'no vault is configured\n' }),
    })
    for (const link of ['synapse://note/demo-001', 'synapse://pipeline/Develop_Feature']) {
      expect(await resolveAppLink(failing, link)).toEqual(
        problem('The link could not be opened: no vault is configured'),
      )
    }
  })
})

describe('a link to a view, a report or a schema', () => {
  it('shows its page', async () => {
    expect(await resolveAppLink(world(), 'synapse://view/Ready_Without_Task')).toEqual({
      kind: 'show',
      page: { kind: 'view', id: 'Ready_Without_Task' },
    })
    expect(await resolveAppLink(world(), 'synapse://report/Vault_Health')).toEqual({
      kind: 'show',
      page: { kind: 'report', id: 'Vault_Health' },
    })
    expect(await resolveAppLink(world(), 'synapse://schema/vault-task-note/v1')).toEqual({
      kind: 'show',
      page: { kind: 'schema', id: 'vault-task-note/v1' },
    })
  })

  it('says when there is none', async () => {
    expect(await resolveAppLink(world(), 'synapse://view/Nope')).toEqual(
      problem('There is no view Nope.'),
    )
    expect(await resolveAppLink(world(), 'synapse://report/Nope')).toEqual(
      problem('There is no report Nope.'),
    )
    expect(await resolveAppLink(world(), 'synapse://schema/nope/v1')).toEqual(
      problem('There is no schema nope/v1.'),
    )
  })
})

describe('a link to a section of a note', () => {
  it('shows the note with the full path of the heading to scroll to', async () => {
    expect(
      await resolveAppLink(world(), 'synapse://note/demo-001#Alternatives%20considered'),
    ).toEqual({ ...note('designs/a b.md'), heading: 'a b::Approach::Alternatives considered' })
  })

  it('shows the note with a notice when it has no such heading', async () => {
    expect(await resolveAppLink(world(), 'synapse://note/demo-001#Nothing')).toEqual({
      ...note('designs/a b.md'),
      notice: 'The note has no heading "Nothing", or more than one.',
    })
  })
})
