import { describe, expect, it } from 'vitest'
import type {
  CliBinary,
  CliOptions,
  CliResult,
  SchemaWrite,
  Transport,
} from '../../shared/transport.ts'
import { marksFor } from './drafts.ts'
import { fakeTransport } from './fake-transport.ts'
import {
  checkSchema,
  deleteOverride,
  deleteSchema,
  failingNotes,
  isShipped,
  listSchemas,
  newOverride,
  newSchema,
  openSchema,
  overrideStart,
  rolesOf,
  saveOverride,
  saveSchema,
  schemaRoles,
  showSchema,
} from './schemas.ts'

const paths = { definitionDirs: [], recordsDir: null }

interface Call {
  binary: CliBinary
  args: readonly string[]
  options: CliOptions | undefined
}

function answering(result: CliResult) {
  const calls: Call[] = []
  const transport = fakeTransport({
    paths,
    files: {},
    cli: (binary, args, options) => {
      calls.push({ binary, args, options })
      return result
    },
  })
  return { transport, calls }
}

const ok = (stdout: unknown): CliResult => ({ code: 0, stdout: JSON.stringify(stdout), stderr: '' })

const listed = {
  schemas: [
    {
      id: 'meeting-note/v1',
      source: 'vault',
      path: '/v/.synapse/schema/meeting-note/v1.synapse',
      notes: 3,
      reserved: false,
      overridden: false,
      id_field: 'meeting_id',
      status: { field: 'state' },
      problem: null,
    },
    {
      id: 'vault-design-note/v1',
      source: 'package',
      path: '/c/schema/vault-design-note/v1.synapse',
      notes: 12,
      reserved: false,
      overridden: true,
      id_field: 'note_id',
      status: { section: 'Status' },
      problem: null,
    },
    {
      id: 'vault-task-note/v1',
      source: 'vault',
      path: '/v/.synapse/schema/vault-task-note/v1.synapse',
      notes: 0,
      reserved: true,
      overridden: false,
      id_field: null,
      status: null,
      problem: 'vault-task-note/v1 is a shipped schema; copy it under a kind name of your own',
    },
  ],
}

const shown = {
  id: 'meeting-note/v1',
  source: 'vault',
  path: '/v/.synapse/schema/meeting-note/v1.synapse',
  text: 'Schema Meeting_Note [Version => 1] {\n}\n',
  override: null,
  summary: {
    id: 'meeting-note/v1',
    fields: [
      {
        name: 'meeting_id',
        type: 'Id',
        required: true,
        rules: ['matches ^[a-z]+-[0-9]+$', 'unique'],
        description: null,
      },
    ],
    sections: [
      {
        title: 'Decisions',
        title_pattern: null,
        level: 2,
        required: true,
        repeatable: false,
        parent: null,
      },
    ],
    checks: [{ name: 'from field meeting_id', message: null }],
    lints: [{ name: 'No_Hard_Wrap', message: null, severity: 'warning' }],
    id_field: 'meeting_id',
    status: { field: 'state' },
  },
  skeleton: '---\nschema: meeting-note/v1\nmeeting_id: \n---\n# \n',
  problem: null,
}

describe('listSchemas', () => {
  it('asks schema list --json and reads every row', async () => {
    const { transport, calls } = answering(ok(listed))
    const schemas = await listSchemas(transport)
    expect(calls).toEqual([
      { binary: 'synapse', args: ['schema', 'list', '--json'], options: undefined },
    ])
    expect(schemas.map((s) => [s.id, s.source, s.notes, s.reserved])).toEqual([
      ['meeting-note/v1', 'vault', 3, false],
      ['vault-design-note/v1', 'package', 12, false],
      ['vault-task-note/v1', 'vault', 0, true],
    ])
    expect(schemas[0]?.status).toEqual({ field: 'state' })
    expect(schemas[1]?.status).toEqual({ section: 'Status' })
    expect(schemas[2]?.problem).toContain('is a shipped schema')
  })

  it('throws with the CLI words when the call fails', async () => {
    const { transport } = answering({ code: 2, stdout: '', stderr: 'synapse schema: no vault\n' })
    await expect(listSchemas(transport)).rejects.toThrow('synapse schema: no vault')
  })

  it('refuses an answer of another form', async () => {
    const { transport } = answering(ok({ schemas: [{ id: 'x' }] }))
    await expect(listSchemas(transport)).rejects.toThrow('a form this app does not know')
  })
})

describe('showSchema', () => {
  it('asks schema show <id> --json and reads the text, summary and skeleton', async () => {
    const { transport, calls } = answering(ok(shown))
    const schema = await showSchema(transport, 'meeting-note/v1')
    expect(calls[0]?.args).toEqual(['schema', 'show', 'meeting-note/v1', '--json'])
    expect(schema.text).toBe(shown.text)
    expect(schema.summary?.id_field).toBe('meeting_id')
    expect(schema.summary?.fields[0]?.rules).toEqual(['matches ^[a-z]+-[0-9]+$', 'unique'])
    expect(schema.summary?.lints[0]?.name).toBe('No_Hard_Wrap')
    expect(schema.skeleton).toContain('schema: meeting-note/v1')
  })

  it('reads a schema that cannot be used, which exits 1 with its text', async () => {
    const broken = {
      ...shown,
      summary: null,
      skeleton: null,
      problem: '2:10: Type => Status needs Enum',
    }
    const { transport } = answering({ code: 1, stdout: JSON.stringify(broken), stderr: 'x' })
    const schema = await showSchema(transport, 'meeting-note/v1')
    expect(schema.problem).toBe('2:10: Type => Status needs Enum')
    expect(schema.summary).toBeNull()
    expect(schema.text).toBe(shown.text)
  })

  it('throws for an unknown id', async () => {
    const { transport } = answering({
      code: 1,
      stdout: '',
      stderr: 'synapse schema: no schema nope/v1\n',
    })
    await expect(showSchema(transport, 'nope/v1')).rejects.toThrow('no schema nope/v1')
  })
})

describe('showSchema with an override', () => {
  it('reads the override and the parts it changes', async () => {
    const override = {
      path: '/v/.synapse/schema-overrides/vault-design-note/v1.synapse',
      text: 'Override Vault_Design_Note [Version => 1] {\n   Lint No_Hard_Wrap [Severity => Error];\n}\n',
      parts: [
        { kind: 'Lint', name: 'No_Hard_Wrap', attributes: [{ name: 'Severity', value: 'Error' }] },
      ],
    }
    const { transport } = answering(
      ok({ ...shown, id: 'vault-design-note/v1', source: 'package', override }),
    )
    expect((await showSchema(transport, 'vault-design-note/v1')).override).toEqual(override)
  })
})

describe('overrideStart', () => {
  it('starts an override of the schema, with the names of its parts by kind as comments', () => {
    const text = overrideStart({
      id: 'vault-design-note/v1',
      summary: {
        ...shown.summary,
        fields: [
          { ...shown.summary.fields[0]!, name: 'note_id' },
          { ...shown.summary.fields[0]!, name: 'title' },
        ],
        sections: [
          { ...shown.summary.sections[0]!, title: 'Status' },
          { ...shown.summary.sections[0]!, title: 'Open Questions' },
          { ...shown.summary.sections[0]!, title: null, title_pattern: '^Step [0-9]+$' },
        ],
        checks: [
          { name: 'Filename_Is_Title', message: null },
          { name: 'from field note_id', message: null },
          { name: null, message: 'unnamed' },
        ],
        lints: [{ name: 'No_Hard_Wrap', message: null, severity: 'warning' }],
      },
    })
    expect(text).toBe(
      [
        'Override Vault_Design_Note [Version => 1] {',
        '   -- Name each part to change, with the attributes it sets, such as',
        '   -- Lint No_Hard_Wrap [Severity => Error]; the others stay as vault-design-note/v1 has them.',
        '   -- Field: note_id, title',
        '   -- Section: Status, Open_Questions',
        '   -- Check: Filename_Is_Title',
        '   -- Lint: No_Hard_Wrap',
        '}',
        '',
      ].join('\n'),
    )
  })

  it('takes the version from the id, and leaves out kinds without parts', () => {
    const text = overrideStart({
      id: 'vault-note/v2',
      summary: { ...shown.summary, fields: [], sections: [], checks: [], lints: [] },
    })
    expect(text.split('\n')[0]).toBe('Override Vault_Note [Version => 2] {')
    expect(text).not.toContain('-- Field')
    expect(text.endsWith('}\n')).toBe(true)
  })

  it('names no part of a schema that cannot be used', () => {
    const text = overrideStart({ id: 'vault-task-note/v1', summary: null })
    expect(text).toContain('Override Vault_Task_Note [Version => 1] {')
    expect(text).not.toContain('-- Section')
  })
})

describe('checkSchema', () => {
  it('sends the text on stdin to schema check - --json', async () => {
    const { transport, calls } = answering(ok({ problems: [] }))
    expect(await checkSchema(transport, 'Schema A [Version => 1] {}\n')).toEqual([])
    expect(calls).toEqual([
      {
        binary: 'synapse',
        args: ['schema', 'check', '-', '--json'],
        options: { stdin: 'Schema A [Version => 1] {}\n' },
      },
    ])
  })

  it('reads exit 1 with problems as a text with problems, and a problem reaches a mark', async () => {
    const text = 'Schema A [\n   Field state [Type => Status];\n'
    const { transport } = answering({
      code: 1,
      stdout: JSON.stringify({
        problems: [{ file: '', line: 2, column: 10, message: 'Type => Status needs Enum' }],
      }),
      stderr: '',
    })
    const problems = await checkSchema(transport, text)
    expect(problems).toEqual([
      { severity: 'error', file: null, line: 2, column: 10, message: 'Type => Status needs Enum' },
    ])
    const from = text.indexOf('state')
    expect(marksFor(text, problems)).toEqual([
      { from, to: from + 'state'.length, severity: 'error', message: 'Type => Status needs Enum' },
    ])
  })

  it('throws when the check cannot run', async () => {
    const { transport } = answering({ code: 1, stdout: '', stderr: 'cannot read stdin' })
    await expect(checkSchema(transport, 'x')).rejects.toThrow('cannot read stdin')
  })
})

describe('newSchema', () => {
  it('asks schema new <kind> --json and gives the id and path', async () => {
    const made = { id: 'meeting-note/v1', path: '/v/.synapse/schema/meeting-note/v1.synapse' }
    const { transport, calls } = answering(ok(made))
    expect(await newSchema(transport, 'meeting-note')).toEqual(made)
    expect(calls[0]?.args).toEqual(['schema', 'new', 'meeting-note', '--json'])
  })

  it('throws with the CLI words when the kind is refused', async () => {
    const { transport } = answering({
      code: 1,
      stdout: '',
      stderr: 'synapse schema: vault-task-note/v1 is a shipped schema\n',
    })
    await expect(newSchema(transport, 'vault-task-note')).rejects.toThrow('is a shipped schema')
  })
})

describe('saveSchema and deleteSchema', () => {
  function writing() {
    const writes: SchemaWrite[] = []
    const transport: Transport = {
      ...fakeTransport({ paths, files: {} }),
      writeSchema: (item) => {
        writes.push(item)
        return Promise.resolve({ path: `/v/.synapse/schema/${item.id}.synapse` })
      },
    }
    return { transport, writes }
  }

  it('saves through schema.write with the text that was read', async () => {
    const { transport, writes } = writing()
    expect(await saveSchema(transport, 'meeting-note/v1', 'old\n', 'new\n')).toBe(
      '/v/.synapse/schema/meeting-note/v1.synapse',
    )
    expect(writes).toEqual([
      { mode: 'replace', id: 'meeting-note/v1', previous: 'old\n', text: 'new\n' },
    ])
  })

  it('deletes through schema.write', async () => {
    const { transport, writes } = writing()
    await deleteSchema(transport, 'meeting-note/v1')
    expect(writes).toEqual([{ mode: 'delete', id: 'meeting-note/v1' }])
  })

  it('creates, saves and deletes an override through schema.write with the target override', async () => {
    const { transport, writes } = writing()
    await newOverride(transport, 'vault-note/v1', 'new\n')
    await saveOverride(transport, 'vault-note/v1', 'new\n', 'newer\n')
    await deleteOverride(transport, 'vault-note/v1')
    expect(writes).toEqual([
      { mode: 'create', target: 'override', id: 'vault-note/v1', text: 'new\n' },
      {
        mode: 'replace',
        target: 'override',
        id: 'vault-note/v1',
        previous: 'new\n',
        text: 'newer\n',
      },
      { mode: 'delete', target: 'override', id: 'vault-note/v1' },
    ])
  })
})

describe('openSchema', () => {
  const shown = (id: string, source: 'vault' | 'package') => ({
    id,
    source,
    path: `/p/${id}.synapse`,
    text: 'Schema X [Version => 1] { }',
    override: null,
    summary: null,
    skeleton: null,
    problem: 'not usable',
  })
  const opening = (answers: { list: CliResult; show: CliResult }) => {
    const calls: string[] = []
    const transport = fakeTransport({
      paths,
      files: {},
      cli: (_binary, args) => {
        calls.push(args.join(' '))
        return args[1] === 'list' ? answers.list : answers.show
      },
    })
    return { transport, calls }
  }
  const refused: CliResult = { code: 1, stdout: '', stderr: 'synapse schema: no schema x/v1\n' }

  it('asks for the list and the schema at once, and not for the health of the notes', async () => {
    const id = 'meeting-note/v1'
    const { transport, calls } = opening({ list: ok(listed), show: ok(shown(id, 'vault')) })
    const opened = openSchema(transport, id)
    expect(calls).toEqual(['schema list --json', `schema show ${id} --json`])
    expect((await opened)?.listed.notes).toBe(3)
    expect((await opened)?.shown.path).toBe(`/p/${id}.synapse`)
    expect(calls).toHaveLength(2)
  })

  it('takes the row of the schema that was shown when two share an id', async () => {
    const id = 'vault-design-note/v1'
    const [, shipped] = listed.schemas
    const both = { schemas: [{ ...shipped, source: 'vault', reserved: true }, shipped] }
    const { transport } = opening({ list: ok(both), show: ok(shown(id, 'package')) })
    expect((await openSchema(transport, id))?.listed.source).toBe('package')
  })

  it('is null for a schema that is not in the list', async () => {
    const { transport } = opening({ list: ok(listed), show: refused })
    expect(await openSchema(transport, 'x/v1')).toBeNull()
  })

  it('fails with the words of the call that failed', async () => {
    const id = 'meeting-note/v1'
    const noShow = opening({ list: ok(listed), show: refused })
    await expect(openSchema(noShow.transport, id)).rejects.toThrow('no schema x/v1')
    const noList = opening({
      list: { code: 1, stdout: '', stderr: 'no vault' },
      show: ok(shown(id, 'vault')),
    })
    await expect(openSchema(noList.transport, id)).rejects.toThrow('no vault')
  })
})

describe('failingNotes', () => {
  const report = {
    format: 'synapse-vault-check/v1',
    notes: { checked: 20, conformant: 15, violations: 3, legacy: 2 },
    violations: [
      {
        name: 'meetings/a.md',
        message: 'frontmatter.meeting_id: required',
        schema: 'meeting-note/v1',
        schema_source: 'vault',
      },
      {
        name: 'meetings/a.md',
        message: 'section Decisions: required',
        schema: 'meeting-note/v1',
        schema_source: 'vault',
      },
      {
        name: 'designs/b.md',
        message: 'section Status: required',
        schema: 'vault-design-note/v1',
        schema_source: 'package',
      },
      { name: 'x/c.md', message: 'FileNotFound', schema: 'gone/v1', schema_source: null },
    ],
    definitions: [],
    problems: [],
    lint: [],
  }

  it('gives the failing notes of the schema, each with its first problem', async () => {
    const { transport, calls } = answering({ code: 1, stdout: JSON.stringify(report), stderr: '' })
    expect(await failingNotes(transport, 'meeting-note/v1')).toEqual([
      { path: 'meetings/a.md', message: 'frontmatter.meeting_id: required' },
    ])
    expect(calls[0]?.args).toEqual(['vault-check', '--format', 'json'])
  })

  it('gives none when every note passes', async () => {
    const { transport } = answering(ok({ ...report, violations: [] }))
    expect(await failingNotes(transport, 'meeting-note/v1')).toEqual([])
  })
})

describe('isShipped', () => {
  it('is true for a package schema only', () => {
    expect(isShipped({ source: 'package' })).toBe(true)
    expect(isShipped({ source: 'vault' })).toBe(false)
  })
})

describe('the roles of the schemas', () => {
  it('are each usable schema with its id field and status', () => {
    const roles = rolesOf(listed.schemas as Parameters<typeof rolesOf>[0])
    expect([...roles.entries()]).toEqual([
      ['meeting-note/v1', { idField: 'meeting_id', status: { field: 'state' } }],
      ['vault-design-note/v1', { idField: 'note_id', status: { section: 'Status' } }],
    ])
  })

  it('are read once, and again after a schema is saved', async () => {
    const calls: string[][] = []
    const transport: Transport = {
      ...fakeTransport({
        paths,
        files: {},
        cli: (_binary, args) => {
          calls.push([...args])
          return ok(listed)
        },
      }),
      writeSchema: (item) => Promise.resolve({ path: `/v/.synapse/schema/${item.id}.synapse` }),
    }
    const first = await schemaRoles(transport)
    expect(await schemaRoles(transport)).toBe(first)
    expect(calls).toEqual([['schema', 'list', '--json']])
    await saveSchema(transport, 'meeting-note/v1', 'old\n', 'new\n')
    await schemaRoles(transport)
    expect(calls).toHaveLength(2)
  })

  it('are read again after a read that failed', async () => {
    let answer: CliResult = { code: 2, stdout: '', stderr: 'no vault' }
    const transport = fakeTransport({ paths, files: {}, cli: () => answer })
    await expect(schemaRoles(transport)).rejects.toThrow('no vault')
    answer = ok(listed)
    expect((await schemaRoles(transport)).size).toBe(2)
  })
})
