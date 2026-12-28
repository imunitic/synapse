import { describe, expect, it } from 'vitest'
import type { CliBinary, CliOptions, CliResult } from '../../shared/transport.ts'
import { marksFor } from './drafts.ts'
import { fakeTransport } from './fake-transport.ts'
import {
  checkDraft,
  checkSource,
  idTakenInVault,
  listReports,
  listViews,
  previewSource,
  reportsUsing,
  runReport,
  runView,
  searchRule,
  templateFor,
  vaultErrorText,
  type ReportDefinition,
} from './views.ts'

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

const views = {
  format: 'synapse-vault-search-definitions/v1',
  views: [
    {
      id: 'Tasks_Open',
      description: 'Task notes that are to do or in progress.',
      shipped: true,
      file: '/c/views/Tasks_Open.synapse',
      fields: ['frontmatter.title', 'frontmatter.status'],
    },
    {
      id: 'Mine',
      description: '',
      shipped: false,
      file: '/v/.synapse/views/Mine.synapse',
      fields: [],
    },
  ],
}

const status: ReportDefinition = {
  id: 'Status',
  description: 'What in the vault needs a decision.',
  shipped: true,
  file: '/c/reports/Status.synapse',
  sections: [
    { id: 'In_Progress', title: 'In progress', view: 'Tasks_Open' },
    { id: 'Own', title: 'Own', view: null },
  ],
}

const other: ReportDefinition = {
  id: 'Other',
  description: '',
  shipped: false,
  file: '/v/.synapse/reports/Other.synapse',
  sections: [{ id: 'Mine', title: 'Mine', view: 'Mine' }],
}

const rows = {
  format: 'synapse-vault-search/v1',
  sections: [
    {
      id: 'In_Progress',
      title: 'In progress',
      rows: [
        {
          path: 'tasks/a.md',
          fields: { 'frontmatter.title': 'A', 'frontmatter.priority': 2, tags: ['x'] },
        },
      ],
    },
    { id: 'Own', title: 'Own', rows: [] },
  ],
}

function check(problems: { file: string; line: number; column: number; message: string }[]) {
  return {
    format: 'synapse-vault-check/v1',
    notes: { checked: 0, conformant: 0, violations: 0, legacy: 0 },
    violations: [],
    definitions: problems.length === 0 ? [{ file: '', id: 'Draft', kind: 'view' }] : [],
    problems,
    lint: [],
  }
}

describe('listing views and reports', () => {
  it('runs vault-search --views as JSON and reads each view', async () => {
    const { transport, calls } = answering(ok(views))
    expect(await listViews(transport)).toEqual(views.views)
    expect(calls).toEqual([
      {
        binary: 'synapse',
        args: ['vault-search', '--views', '--format', 'json'],
        options: undefined,
      },
    ])
  })

  it('runs vault-search --reports as JSON and reads each report with its sections', async () => {
    const { transport, calls } = answering(
      ok({ format: 'synapse-vault-search-definitions/v1', reports: [status] }),
    )
    expect(await listReports(transport)).toEqual([status])
    expect(calls.map((c) => c.args)).toEqual([['vault-search', '--reports', '--format', 'json']])
  })

  it('throws with the CLI words when it fails, and on a format it does not know', async () => {
    await expect(
      listViews(answering({ code: 1, stdout: '', stderr: 'synapse: no vault\n' }).transport),
    ).rejects.toThrow('synapse: no vault')
    await expect(listViews(answering(ok({ format: 'other/v9' })).transport)).rejects.toThrow(
      'a form this app does not know',
    )
    await expect(
      listViews(answering({ code: 0, stdout: 'not json', stderr: '' }).transport),
    ).rejects.toThrow('did not answer JSON')
  })
})

describe('running a view or a report', () => {
  it('runs a view by its id and keeps the type of each value', async () => {
    const { transport, calls } = answering(ok(rows))
    const sections = await runView(transport, 'Tasks_Open')
    expect(calls.map((c) => c.args)).toEqual([
      ['vault-search', '--view', 'Tasks_Open', '--format', 'json'],
    ])
    expect(sections[0]?.rows[0]?.fields).toEqual({
      'frontmatter.title': 'A',
      'frontmatter.priority': 2,
      tags: ['x'],
    })
  })

  it('runs a report by its id, one section each, in order', async () => {
    const { transport, calls } = answering(ok(rows))
    const sections = await runReport(transport, 'Status')
    expect(calls.map((c) => c.args)).toEqual([
      ['vault-search', '--report', 'Status', '--format', 'json'],
    ])
    expect(sections.map((s) => s.id)).toEqual(['In_Progress', 'Own'])
  })

  it('throws the problems of a definition that cannot be used', async () => {
    const stderr = "/v/.synapse/views/Mine.synapse:1:6: the view 'Mine' needs 'Fields'\n"
    await expect(
      runView(answering({ code: 1, stdout: '', stderr }).transport, 'Mine'),
    ).rejects.toThrow("the view 'Mine' needs 'Fields'")
  })
})

describe('searchRule', () => {
  it('sends the rule as JSON on stdin with the fields, and reads the rows of all sections', async () => {
    const { transport, calls } = answering(ok(rows))
    const rule = { '==': [{ var: 'frontmatter.status' }, 'TODO'] }
    const found = await searchRule(transport, rule, ['frontmatter.title', 'frontmatter.priority'])
    expect(calls).toEqual([
      {
        binary: 'synapse',
        args: [
          'vault-search',
          '--fields',
          'frontmatter.title,frontmatter.priority',
          '--format',
          'json',
        ],
        options: { stdin: JSON.stringify(rule) },
      },
    ])
    expect(found).toEqual([
      {
        path: 'tasks/a.md',
        fields: { 'frontmatter.title': 'A', 'frontmatter.priority': 2, tags: ['x'] },
      },
    ])
  })

  it('throws when the answer is not JSON', async () => {
    await expect(
      searchRule(answering({ code: 0, stdout: 'not json', stderr: '' }).transport, true, ['x']),
    ).rejects.toThrow('did not answer JSON')
  })
})

describe('checking a draft', () => {
  const text = 'View Draft [\n   Where => {},\n   Fieldz => []\n];\n'

  it('runs vault-check --source - with the text on stdin', async () => {
    const { transport, calls } = answering(ok(check([])))
    expect(await checkSource(transport, text)).toEqual([])
    expect(calls).toEqual([
      {
        binary: 'synapse',
        args: ['vault-check', '--source', '-', '--format', 'json'],
        options: { stdin: text },
      },
    ])
  })

  it('names what a draft declares, by its id and kind', async () => {
    const { transport } = answering(ok(check([])))
    expect(await checkDraft(transport, text)).toEqual({
      problems: [],
      definitions: [{ id: 'Draft', kind: 'view' }],
    })
  })

  it('reads the problems of a draft that exits 1, and a problem reaches a mark', async () => {
    const { transport } = answering({
      code: 1,
      stdout: JSON.stringify(
        check([
          { file: '', line: 3, column: 4, message: "'Fieldz' is not an attribute of a view" },
        ]),
      ),
      stderr: '',
    })
    const problems = await checkSource(transport, text)
    expect(problems).toEqual([
      {
        severity: 'error',
        file: null,
        line: 3,
        column: 4,
        message: "'Fieldz' is not an attribute of a view",
      },
    ])
    const from = text.indexOf('Fieldz')
    expect(marksFor(text, problems)).toEqual([
      {
        from,
        to: from + 'Fieldz'.length,
        severity: 'error',
        message: "'Fieldz' is not an attribute of a view",
      },
    ])
  })

  it('throws when the check cannot run', async () => {
    await expect(
      checkSource(answering({ code: 2, stdout: '', stderr: 'usage: ...' }).transport, text),
    ).rejects.toThrow('usage: ...')
  })
})

describe('previewing a draft', () => {
  it('runs vault-search with the draft on stdin and gives its rows', async () => {
    const { transport, calls } = answering(ok(rows))
    const preview = await previewSource(transport, 'report', 'Status', 'Report Status {}')
    expect(calls).toEqual([
      {
        binary: 'synapse',
        args: ['vault-search', '--report', 'Status', '--source', '-', '--format', 'json'],
        options: { stdin: 'Report Status {}' },
      },
    ])
    expect(preview.problems).toEqual([])
    expect(preview.sections.map((s) => s.title)).toEqual(['In progress', 'Own'])
  })

  it('gives the problems of a draft that cannot be used, with their place', async () => {
    const text = 'View Draft [Where => {"==": [1, 1]}];\n'
    const { transport, calls } = answering({
      code: 1,
      stdout: '',
      stderr: "1:6: the view 'Draft' needs 'Fields'\n",
    })
    const preview = await previewSource(transport, 'view', 'Draft', text)
    expect(calls.map((c) => c.args)).toEqual([
      ['vault-search', '--view', 'Draft', '--source', '-', '--format', 'json'],
    ])
    expect(preview).toEqual({
      sections: [],
      problems: [
        {
          severity: 'error',
          file: null,
          line: 1,
          column: 6,
          message: "the view 'Draft' needs 'Fields'",
        },
      ],
    })
    expect(marksFor(text, preview.problems)).toEqual([
      { from: 5, to: 10, severity: 'error', message: "the view 'Draft' needs 'Fields'" },
    ])
  })

  it('keeps a line without a place whole, and throws when nothing was printed', async () => {
    const { transport } = answering({ code: 1, stdout: '', stderr: 'synapse: no vault\n' })
    expect((await previewSource(transport, 'view', 'Draft', '')).problems).toEqual([
      { severity: 'error', file: null, line: null, column: null, message: 'synapse: no vault' },
    ])
    await expect(
      previewSource(answering({ code: 1, stdout: '', stderr: '' }).transport, 'view', 'D', ''),
    ).rejects.toThrow('failed')
  })
})

describe('reportsUsing', () => {
  it('gives the reports with a section that names the view', () => {
    expect(reportsUsing([status, other], 'Tasks_Open')).toEqual([status])
    expect(reportsUsing([status, other], 'Mine')).toEqual([other])
    expect(reportsUsing([status, other], 'Nobody')).toEqual([])
  })
})

describe('idTakenInVault', () => {
  const list = views.views

  it('lets a new id through, and one only a shipped definition has', () => {
    expect(idTakenInVault('view', 'Fresh', list, [status, other])).toBeNull()
    expect(idTakenInVault('report', 'Status', list, [status, other])).toBeNull()
    expect(idTakenInVault('view', 'Tasks_Open', list, [status, other])).toBeNull()
    expect(idTakenInVault('report', 'Tasks_Open', list, [status, other])).toBeNull()
  })

  it('refuses an id a vault definition of the same kind has', () => {
    expect(idTakenInVault('view', 'Mine', list, [])).toBe(
      'A view named Mine is already in the vault.',
    )
    expect(idTakenInVault('report', 'Other', [], [other])).toBe(
      'A report named Other is already in the vault.',
    )
  })

  it('refuses an id a vault definition of the other kind has, as the vault shares ids', () => {
    expect(idTakenInVault('report', 'Mine', list, [status])).toBe(
      'A view named Mine is already in the vault. The views and reports of a vault share their names.',
    )
    expect(idTakenInVault('view', 'Other', [], [other])).toBe(
      'A report named Other is already in the vault. The views and reports of a vault share their names.',
    )
    const vaultStatus = { ...list[1]!, id: 'Status' }
    expect(idTakenInVault('report', 'Status', [vaultStatus], [status])).toContain(
      'A view named Status is already in the vault.',
    )
  })
})

describe('vaultErrorText', () => {
  it('a failure for want of a vault is said in plain words, and another stays as it is', () => {
    expect(vaultErrorText('synapse-vault: no vault')).toBe('No vault is chosen.')
    expect(vaultErrorText('synapse-vault: the view is broken')).toBe(
      'synapse-vault: the view is broken',
    )
  })
})

describe('templateFor', () => {
  it('declares the id in a new view and a new report', () => {
    expect(templateFor('view', 'Open_Tasks')).toContain('View Open_Tasks [')
    expect(templateFor('view', 'Open_Tasks')).toContain('Fields      => ["frontmatter.title"]')
    expect(templateFor('view', 'Open_Tasks')).toContain('=> [[:note, "status", "TODO"]],')
    expect(templateFor('report', 'Weekly')).toContain('Report Weekly [')
    expect(templateFor('report', 'Weekly')).toContain('[View => Recently_Updated')
  })
})
