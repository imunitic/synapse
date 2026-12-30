import { describe, expect, it, vi } from 'vitest'
import { fakeTransport } from './fake-transport.ts'
import type {
  CliResult,
  HomeView,
  PipelineHomeCard,
  ReportHomeCard,
  Transport,
  ViewHomeCard,
} from '../../shared/transport.ts'
import type { ExecutionSummary, RunEvent } from './executions.ts'
import { readRecordedSession } from './activity.ts'
import {
  cardInputToSave,
  cardRunName,
  cardRuns,
  cardState,
  cardsToRefresh,
  isStale,
  layOut,
  misfitsText,
  cardStep,
  cardWork,
  readCardRuns,
  startCardRun,
  readFinalResult,
  rowCount,
  viewFields,
  isViewCard,
  readViewCard,
  isPipelineCard,
  isReportCard,
  readReportCard,
  reportCardFields,
  reportCardResult,
  viewCardFields,
  viewCardResult,
  type CardResult,
} from './home-cards.ts'
import { parseDescription, type PipelineDescription } from './pipelines.ts'

const LIST: HomeView = {
  layout: 'list',
  items: 'prs',
  title: 'title',
  subtitle: 'repo',
  link: 'url',
  group: 'kind',
}

function card(id: string, title = 'Open PRs', view: HomeView = LIST): PipelineHomeCard {
  return { id, pipeline: 'Open_Prs', title, input: null, view }
}

function run(
  id: string,
  status: ExecutionSummary['status'],
  started: string,
  name: string | null = 'Home: Open PRs',
  pipeline = 'Open_Prs',
): ExecutionSummary {
  return {
    id,
    name,
    pipeline,
    directory: null,
    status,
    started,
    ended: status === 'running' ? null : started,
    currentStep: null,
    stepsRun: null,
    failure: null,
    failureStep: null,
    fired: [],
    attention: null,
    interactive: null,
    parent: null,
  }
}

function result(data: Record<string, unknown>, summary = 'Two open PRs.'): CardResult {
  return { summary, data }
}

describe('cardRuns', () => {
  it('names a run after the card title', () => {
    expect(cardRunName(card('a'))).toBe('Home: Open PRs')
  })

  it('keeps the card runs newest first and ignores runs of the same pipeline with another name', () => {
    const runs = [
      run('old', 'completed', '2026-12-01T08:00:00Z'),
      run('other', 'completed', '2026-12-01T10:00:00Z', 'Home: Something else'),
      run('unnamed', 'completed', '2026-12-01T10:00:00Z', null),
      run('elsewhere', 'completed', '2026-12-01T10:00:00Z', 'Home: Open PRs', 'Other'),
      run('new', 'completed', '2026-12-01T09:00:00Z'),
    ]
    expect(cardRuns(runs, card('a')).map((r) => r.id)).toEqual(['new', 'old'])
  })
})

describe('cardState', () => {
  it('reports a failure after the last completion', () => {
    const runs = [
      run('done', 'completed', '2026-12-01T08:00:00Z'),
      run('broke', 'failed', '2026-12-01T09:00:00Z'),
    ]
    const state = cardState(runs, card('a'))
    expect(state.lastCompleted?.id).toBe('done')
    expect(state.failedSince?.id).toBe('broke')
    expect(state.running).toBeNull()
  })

  it('does not report a failure before the last completion', () => {
    const runs = [
      run('broke', 'interrupted', '2026-12-01T08:00:00Z'),
      run('done', 'completed', '2026-12-01T09:00:00Z'),
    ]
    expect(cardState(runs, card('a')).failedSince).toBeNull()
  })

  it('names the running run', () => {
    const runs = [
      run('done', 'completed', '2026-12-01T08:00:00Z'),
      run('going', 'running', '2026-12-01T09:00:00Z'),
    ]
    expect(cardState(runs, card('a')).running?.id).toBe('going')
  })
})

describe('isStale', () => {
  const now = new Date('2026-12-01T12:00:00Z')

  it('is stale exactly at the interval and past it', () => {
    expect(isStale('2026-12-01T10:00:00Z', 2, now)).toBe(true)
    expect(isStale('2026-12-01T09:00:00Z', 2, now)).toBe(true)
  })

  it('is fresh within the interval', () => {
    expect(isStale('2026-12-01T10:00:01Z', 2, now)).toBe(false)
  })
})

describe('cardsToRefresh', () => {
  it('leaves out a card whose run is going', () => {
    const cards = [card('a'), card('b')]
    expect(cardsToRefresh(cards, new Set(['a'])).map((c) => c.id)).toEqual(['b'])
  })

  it('leaves out a view card, which has no run', () => {
    const view: ViewHomeCard = { id: 'v', vaultView: 'Tasks_Open', title: 'Tasks', view: LIST }
    expect(cardsToRefresh([view, card('b')], new Set()).map((c) => c.id)).toEqual(['b'])
  })

  it('leaves out a report card, which has no run', () => {
    const report: ReportHomeCard = { id: 'r', vaultReport: 'Status', title: 'Status', view: LIST }
    expect(cardsToRefresh([report, card('b')], new Set()).map((c) => c.id)).toEqual(['b'])
  })
})

// A transport whose CLI answers each call with `answer`, and the calls it was given.
function answering(answer: (args: readonly string[]) => CliResult): {
  transport: Transport
  calls: (readonly string[])[]
} {
  const calls: (readonly string[])[] = []
  const transport = fakeTransport({
    paths: { definitionDirs: [], recordsDir: null },
    files: {},
    cli: (_binary, args) => {
      calls.push(args)
      return answer(args)
    },
  })
  return { transport, calls }
}

describe('a view card', () => {
  const viewCard: ViewHomeCard = {
    id: 'tasks',
    vaultView: 'Tasks_Open',
    title: 'Open tasks',
    view: {
      layout: 'list',
      items: 'rows',
      title: 'frontmatter.title',
      badge: 'frontmatter.status',
    },
  }
  const sections = [
    {
      id: 'Tasks_Open',
      title: 'Tasks Open',
      rows: [
        { path: 'tasks/a.md', fields: { 'frontmatter.title': 'A', 'frontmatter.status': 'TODO' } },
        { path: 'tasks/b.md', fields: { 'frontmatter.title': 'B', 'frontmatter.status': null } },
      ],
    },
  ]

  it('is told from a pipeline card by its source', () => {
    expect(isViewCard(viewCard)).toBe(true)
    expect(isViewCard(card('a'))).toBe(false)
  })

  it('turns the rows into a result with the rows, their paths and their count', () => {
    expect(viewCardResult(sections)).toEqual({
      summary: '2 notes',
      data: {
        rows: [
          { 'frontmatter.title': 'A', 'frontmatter.status': 'TODO', path: 'tasks/a.md' },
          { 'frontmatter.title': 'B', 'frontmatter.status': null, path: 'tasks/b.md' },
        ],
        count: 2,
      },
    })
    expect(viewCardResult([{ id: 'x', title: 'x', rows: [] }]).summary).toBe('0 notes')
  })

  it('lays out its rows as a list whose rows open their notes, as tiles and as text', () => {
    const result = viewCardResult(sections)
    expect(layOut(viewCard.view, result, 'path')).toEqual({
      laidOut: {
        layout: 'list',
        groups: [
          {
            heading: null,
            rows: [
              { title: 'A', badge: 'TODO', note: 'tasks/a.md' },
              { title: 'B', note: 'tasks/b.md' },
            ],
          },
        ],
      },
      misfits: [],
    })
    expect(
      layOut({ layout: 'tiles', tiles: [{ field: 'count', label: 'Open' }] }, result).laidOut,
    ).toEqual({ layout: 'tiles', tiles: [{ label: 'Open', value: 2 }] })
    expect(layOut({ layout: 'text' }, result).laidOut).toEqual({
      layout: 'text',
      markdown: '2 notes',
    })
  })

  it("offers the rows with the path and the view's fields, and the count", () => {
    expect(viewCardFields(['frontmatter.title', 'frontmatter.status'])).toEqual({
      lists: [{ name: 'rows', itemFields: ['path', 'frontmatter.title', 'frontmatter.status'] }],
      integers: ['count'],
      strings: [],
    })
    // A view that names the path among its fields offers it once.
    expect(viewCardFields(['path', 'frontmatter.title']).lists[0]?.itemFields).toEqual([
      'path',
      'frontmatter.title',
    ])
  })

  it('is read by running its view each time', async () => {
    const { transport, calls } = answering(() => ({
      code: 0,
      stdout: JSON.stringify({ format: 'synapse-vault-search/v1', sections }),
      stderr: '',
    }))
    expect(await readViewCard(transport, viewCard)).toEqual({
      status: 'ready',
      result: viewCardResult(sections),
    })
    await readViewCard(transport, viewCard)
    expect(calls).toEqual([
      ['vault-search', '--view', 'Tasks_Open', '--format', 'json'],
      ['vault-search', '--view', 'Tasks_Open', '--format', 'json'],
    ])
  })

  it('is missing when no view has its id, and failed when the view cannot be read', async () => {
    const listing = (views: string[]): CliResult => ({
      code: 0,
      stdout: JSON.stringify({
        format: 'synapse-vault-search-definitions/v1',
        views: views.map((id) => ({ id, description: '', shipped: true, file: '', fields: [] })),
      }),
      stderr: '',
    })
    const failing = { code: 1, stdout: '', stderr: 'broken' }
    const gone = answering((args) => (args.includes('--views') ? listing(['Other']) : failing))
    expect(await readViewCard(gone.transport, viewCard)).toEqual({ status: 'missing' })
    const broken = answering((args) =>
      args.includes('--views') ? listing(['Tasks_Open']) : failing,
    )
    expect(await readViewCard(broken.transport, viewCard)).toMatchObject({ status: 'failed' })
  })
})

describe('a report card', () => {
  const reportCard: ReportHomeCard = {
    id: 'status',
    vaultReport: 'Status',
    title: 'Status',
    view: { layout: 'list', items: 'rows', title: 'frontmatter.title', group: 'section' },
  }
  const sections = [
    {
      id: 'Discussing',
      title: 'Discussing',
      rows: [{ path: 'designs/d.md', fields: { 'frontmatter.title': 'D' } }],
    },
    { id: 'Not_Compiled', title: 'Ready, not yet compiled', rows: [] },
    {
      id: 'In_Progress',
      title: 'In progress',
      rows: [
        { path: 'tasks/a.md', fields: { 'frontmatter.title': 'A' } },
        { path: 'tasks/b.md', fields: { 'frontmatter.title': 'B' } },
      ],
    },
  ]

  it('is told from a view card and a pipeline card by its source', () => {
    expect(isReportCard(reportCard)).toBe(true)
    expect(isViewCard(reportCard)).toBe(false)
    expect(isPipelineCard(reportCard)).toBe(false)
    expect(isReportCard(card('a'))).toBe(false)
    expect(isPipelineCard(card('a'))).toBe(true)
  })

  it('lays out its rows under one heading per section, and a section without rows has none', () => {
    const result = reportCardResult(sections)
    expect(result.summary).toBe('3 notes')
    expect(result.data.count).toBe(3)
    expect(layOut(reportCard.view, result, 'path')).toEqual({
      laidOut: {
        layout: 'list',
        groups: [
          { heading: 'Discussing', rows: [{ title: 'D', note: 'designs/d.md' }] },
          {
            heading: 'In progress',
            rows: [
              { title: 'A', note: 'tasks/a.md' },
              { title: 'B', note: 'tasks/b.md' },
            ],
          },
        ],
      },
      misfits: [],
    })
  })

  it('offers the fields of the views its sections name, each once', () => {
    const views = [
      { id: 'A', description: '', shipped: true, file: '', fields: ['frontmatter.title', 'x'] },
      { id: 'B', description: '', shipped: true, file: '', fields: ['frontmatter.title', 'y'] },
    ]
    const report = {
      id: 'R',
      description: '',
      shipped: false,
      file: '',
      sections: [
        { id: 'a', title: 'A', view: 'A' },
        { id: 'own', title: 'Own', view: null },
        { id: 'b', title: 'B', view: 'B' },
      ],
    }
    expect(reportCardFields(report, views).lists).toEqual([
      { name: 'rows', itemFields: ['path', 'frontmatter.title', 'x', 'y'] },
    ])
  })

  it('is read by running its report', async () => {
    const { transport, calls } = answering(() => ({
      code: 0,
      stdout: JSON.stringify({ format: 'synapse-vault-search/v1', sections }),
      stderr: '',
    }))
    expect(await readReportCard(transport, reportCard)).toEqual({
      status: 'ready',
      result: reportCardResult(sections),
    })
    expect(calls).toEqual([['vault-search', '--report', 'Status', '--format', 'json']])
  })

  it('is missing when no report has its id, and failed when the report cannot be read', async () => {
    const listing = (reports: string[]): CliResult => ({
      code: 0,
      stdout: JSON.stringify({
        format: 'synapse-vault-search-definitions/v1',
        reports: reports.map((id) => ({
          id,
          description: '',
          shipped: true,
          file: '',
          sections: [],
        })),
      }),
      stderr: '',
    })
    const failing = { code: 1, stdout: '', stderr: 'broken' }
    const gone = answering((args) => (args.includes('--reports') ? listing(['Other']) : failing))
    expect(await readReportCard(gone.transport, reportCard)).toEqual({ status: 'missing' })
    const broken = answering((args) => (args.includes('--reports') ? listing(['Status']) : failing))
    expect(await readReportCard(broken.transport, reportCard)).toMatchObject({ status: 'failed' })
  })
})

describe('layOut', () => {
  it('shows List rows under group headings in first-seen order', () => {
    const { laidOut, misfits } = layOut(
      LIST,
      result({
        prs: [
          { title: 'Fix login', repo: 'web', url: 'https://example.com/1', kind: 'review' },
          { title: 'Add cache', repo: 'api', url: 'https://example.com/2', kind: 'mine' },
          { title: 'Bump deps', repo: 'web', url: 'https://example.com/3', kind: 'review' },
        ],
      }),
    )
    expect(misfits).toEqual([])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [
        {
          heading: 'review',
          rows: [
            { title: 'Fix login', subtitle: 'web', link: 'https://example.com/1' },
            { title: 'Bump deps', subtitle: 'web', link: 'https://example.com/3' },
          ],
        },
        {
          heading: 'mine',
          rows: [{ title: 'Add cache', subtitle: 'api', link: 'https://example.com/2' }],
        },
      ],
    })
  })

  it('drops a link that is not http or https and names it', () => {
    const { laidOut, misfits } = layOut(
      LIST,
      result({ prs: [{ title: 'Fix', repo: 'web', url: 'file:///etc/passwd', kind: 'mine' }] }),
    )
    expect(misfitsText(misfits)).toBe(
      'Some rows do not fit: the field url in Link of a row holds no web address.',
    )
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [{ heading: 'mine', rows: [{ title: 'Fix', subtitle: 'web' }] }],
    })
  })

  it('gives no rows and one misfit when the items field is missing', () => {
    const { laidOut, misfits } = layOut(LIST, result({ other: [] }))
    expect(laidOut).toEqual({ layout: 'list', groups: [] })
    expect(misfits.map((m) => m.field)).toEqual(['prs'])
  })

  it('names a Tiles field with a string value and shows the rest', () => {
    const view: HomeView = {
      layout: 'tiles',
      tiles: [
        { field: 'open', label: 'Open' },
        { field: 'stale', label: 'Stale' },
      ],
    }
    const { laidOut, misfits } = layOut(view, result({ open: 4, stale: 'two' }))
    expect(laidOut).toEqual({ layout: 'tiles', tiles: [{ label: 'Open', value: 4 }] })
    expect(misfits.map((m) => m.field)).toEqual(['stale'])
  })

  it('colours a badge from its tone field and ignores an unknown word', () => {
    const view: HomeView = {
      layout: 'list',
      items: 'prs',
      title: 'title',
      badge: 'state',
      tone: 'tone',
    }
    const { laidOut, misfits } = layOut(
      view,
      result({
        prs: [
          { title: 'Fix', state: 'FAILED', tone: 'bad' },
          { title: 'Add', state: 'OPEN', tone: 'neutral' },
          { title: 'Bump', state: 'OK', tone: 'purple' },
          { title: 'Drop', state: 'WAIT', tone: 'warn' },
        ],
      }),
    )
    expect(misfits).toEqual([])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [
        {
          heading: null,
          rows: [
            { title: 'Fix', badge: 'FAILED', tone: 'bad' },
            { title: 'Add', badge: 'OPEN' },
            { title: 'Bump', badge: 'OK' },
            { title: 'Drop', badge: 'WAIT', tone: 'warn' },
          ],
        },
      ],
    })
  })

  it('names a tone field with a value that is not text', () => {
    const view: HomeView = { layout: 'list', items: 'prs', title: 'title', tone: 'tone' }
    const { laidOut, misfits } = layOut(
      view,
      result({ prs: [{ title: 'Fix', tone: { good: 1 } }] }),
    )
    expect(misfits.map((m) => m.field)).toEqual(['tone'])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [{ heading: null, rows: [{ title: 'Fix' }] }],
    })
  })

  it('adds a second link with its label and drops one that is not http or https', () => {
    const view: HomeView = {
      layout: 'list',
      items: 'prs',
      title: 'title',
      link2: 'build',
      link2Label: 'Build',
    }
    const { laidOut, misfits } = layOut(
      view,
      result({
        prs: [
          { title: 'Fix', build: 'https://example.com/build/1' },
          { title: 'Add', build: 'javascript:alert(1)' },
          { title: 'Bump' },
        ],
      }),
    )
    expect(misfits.map((m) => m.field)).toEqual(['build'])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [
        {
          heading: null,
          rows: [
            { title: 'Fix', link2: 'https://example.com/build/1', link2Label: 'Build' },
            { title: 'Add' },
            { title: 'Bump' },
          ],
        },
      ],
    })
  })

  it('adds details with their label, shows empty details as none and names details that are not text', () => {
    const view: HomeView = {
      layout: 'list',
      items: 'tickets',
      title: 'title',
      details: 'last_comment',
      detailsLabel: 'Last comment',
    }
    const { laidOut, misfits } = layOut(
      view,
      result({
        tickets: [
          { title: 'CORE-1', last_comment: 'Merged.\nWaiting for QA.' },
          { title: 'CORE-2', last_comment: '  ' },
          { title: 'CORE-3' },
          { title: 'CORE-4', last_comment: ['not', 'text'] },
        ],
      }),
    )
    expect(misfits.map((m) => m.field)).toEqual(['last_comment'])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [
        {
          heading: null,
          rows: [
            { title: 'CORE-1', details: 'Merged.\nWaiting for QA.', detailsLabel: 'Last comment' },
            { title: 'CORE-2' },
            { title: 'CORE-3' },
            { title: 'CORE-4' },
          ],
        },
      ],
    })
  })

  it('colours a tile from a string field of the data and names a tone field that is not a string', () => {
    const view: HomeView = {
      layout: 'tiles',
      tiles: [
        { field: 'failed', label: 'Failed', tone: 'failed_tone' },
        { field: 'open', label: 'Open', tone: 'open_tone' },
        { field: 'stale', label: 'Stale', tone: 'stale_tone' },
        { field: 'merged', label: 'Merged', tone: 'merged_tone' },
      ],
    }
    const { laidOut, misfits } = layOut(
      view,
      result({
        failed: 2,
        failed_tone: 'bad',
        open: 4,
        open_tone: 'neutral',
        stale: 1,
        stale_tone: 3,
        merged: 5,
      }),
    )
    expect(laidOut).toEqual({
      layout: 'tiles',
      tiles: [
        { label: 'Failed', value: 2, tone: 'bad' },
        { label: 'Open', value: 4 },
        { label: 'Stale', value: 1 },
        { label: 'Merged', value: 5 },
      ],
    })
    expect(misfits.map((m) => m.field)).toEqual(['stale_tone'])
  })

  it('shows the summary in a Text card', () => {
    const { laidOut, misfits } = layOut({ layout: 'text' }, result({}, '**Two** open PRs.'))
    expect(laidOut).toEqual({ layout: 'text', markdown: '**Two** open PRs.' })
    expect(misfits).toEqual([])
  })
})

describe('readFinalResult', () => {
  it('reads the summary and data of the previous output', () => {
    const record = JSON.stringify({
      status: 'completed',
      state: { previous_output: { outcome: 'Done', summary: 'Two.', data: { prs: [] } } },
    })
    expect(readFinalResult(record)).toEqual({ summary: 'Two.', data: { prs: [] } })
  })

  it('is null for a record without previous_output', () => {
    expect(readFinalResult(JSON.stringify({ status: 'completed', state: {} }))).toBeNull()
    expect(readFinalResult(JSON.stringify({ state: { previous_output: null } }))).toBeNull()
  })

  it('is null for text that is not JSON', () => {
    expect(readFinalResult('not json')).toBeNull()
  })
})

describe('viewFields', () => {
  const field = (name: string, type: string, items?: unknown) => ({
    name,
    type,
    required: true,
    description: '',
    ...(items === undefined ? {} : { items }),
  })

  // `show --format json` lists only the edges a definition writes: a step that falls through to the
  // next one, or the last step that falls through to the end, has none.
  function described(edges: unknown[] = []): PipelineDescription {
    const step = (name: string, outcomeData: unknown[]) => ({
      name,
      harness: 'claude',
      model: null,
      permissions: 'Workspace_Write',
      timeout_seconds: 60,
      retries: 0,
      data: { fields: [field('total', 'integer'), field('note', 'string')], checks: [] },
      outcomes: [{ word: 'Done', meaning: 'Done.', data: outcomeData }],
      role: null,
      assignment: null,
      origins: [],
    })
    const description = parseDescription({
      format: 'synapse-pipeline-description/v1',
      name: 'Open_Prs',
      steps: [
        step('Prepare', [field('draft', 'integer')]),
        step('Fetch_Prs', [
          field('prs', 'list', { fields: [field('title', 'string'), field('url', 'string')] }),
          field('tags', 'list', 'string'),
        ]),
      ],
      edges,
      limits: { default_timeout_seconds: 60, step_ceiling: 10, runner: 'claude' },
    })
    if (description === null) throw new Error('the fixture is not a description')
    return description
  }

  it('lists only list fields with item fields and integer fields of the final step', () => {
    expect(viewFields(described())).toEqual({
      lists: [{ name: 'prs', itemFields: ['title', 'url'] }],
      integers: ['total'],
      strings: ['note'],
    })
  })

  it('also offers the fields of a step with an edge to End', () => {
    const toEnd = {
      index: 0,
      from: 'Prepare',
      to: 'End',
      guard: { '==': [{ var: 'outcome' }, 'Done'] },
      max_iterations: null,
    }
    expect(viewFields(described([toEnd]))).toEqual({
      lists: [{ name: 'prs', itemFields: ['title', 'url'] }],
      integers: ['total', 'draft'],
      strings: ['note'],
    })
  })
})

describe('cardInputToSave', () => {
  const saved: PipelineHomeCard = { ...card('c1'), input: { repo: 'synapse' } }
  const typed = { ok: true as const, value: { repo: 'other' } }

  it('keeps the input of a changed card while its pipeline is loading or cannot be read', () => {
    for (const read of ['loading', 'failed'] as const) {
      expect(
        cardInputToSave({ card: saved, pipeline: 'Open_Prs', read, declaresInput: false, typed }),
      ).toEqual({ ok: true, input: { repo: 'synapse' } })
    }
  })

  it('takes the typed input once the pipeline is read, and none when it declares none', () => {
    const ready = { card: saved, pipeline: 'Open_Prs', read: 'ready' as const, typed }
    expect(cardInputToSave({ ...ready, declaresInput: true })).toEqual({
      ok: true,
      input: { repo: 'other' },
    })
    expect(cardInputToSave({ ...ready, declaresInput: false })).toEqual({ ok: true, input: null })
    expect(
      cardInputToSave({ ...ready, declaresInput: true, typed: { ok: false, error: 'bad JSON' } }),
    ).toEqual({ ok: false, error: 'bad JSON' })
  })

  it('waits for a new pipeline to be read, and saves no input when it cannot be', () => {
    const other = { card: saved, pipeline: 'Other', declaresInput: false, typed }
    expect(cardInputToSave({ ...other, read: 'loading' }).ok).toBe(false)
    expect(cardInputToSave({ ...other, read: 'failed' })).toEqual({ ok: true, input: null })
    expect(cardInputToSave({ ...other, card: null, read: 'failed' })).toEqual({
      ok: true,
      input: null,
    })
  })
})

describe('readCardRuns', () => {
  const record = (id: string, status: string, summary: string, name = 'Home: Open PRs') =>
    JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id,
      pipeline: 'Open_Prs',
      started: '2026-11-07T08:00:00+01:00',
      ended: status === 'running' ? null : '2026-11-07T08:01:00+01:00',
      status,
      current_step: null,
      state: { previous_output: { outcome: 'Done', summary, data: {} } },
      name,
    })

  it('reads the runs and the last result from the card records folder, not the default one', async () => {
    const transport = fakeTransport({
      paths: { definitionDirs: [], recordsDir: '/w/pipelines' },
      cardRecords: { c1: '/w/home-records/c1' },
      files: {
        '/w/home-records/c1/pipelines/exec-a/execution.json': record('exec-a', 'completed', 'own'),
        '/w/home-records/c1/pipelines/exec-a/name': 'Home: Open PRs',
        '/w/pipelines/exec-b/execution.json': record('exec-b', 'completed', 'default'),
        '/w/pipelines/exec-b/name': 'Home: Open PRs',
      },
    })
    const read = await readCardRuns(transport, card('c1'))
    expect(read.runs.lastCompleted?.id).toBe('exec-a')
    expect(read.result?.summary).toBe('own')
  })

  it('has no run and no result for a card whose folder holds none', async () => {
    const transport = fakeTransport({
      paths: { definitionDirs: [], recordsDir: '/w/pipelines' },
      cardRecords: { c1: '/w/home-records/c1' },
      files: {
        '/w/pipelines/exec-b/execution.json': record('exec-b', 'completed', 'default'),
        '/w/pipelines/exec-b/name': 'Home: Open PRs',
      },
    })
    const read = await readCardRuns(transport, card('c1'))
    expect(read.runs).toEqual({ running: null, lastCompleted: null, failedSince: null })
    expect(read.result).toBeNull()
  })
})

describe('startCardRun', () => {
  it("starts the run in the card's folder with the card's records folder", async () => {
    const startRun = vi.fn<Transport['startRun']>(() => Promise.resolve({ executionId: 'exec-1' }))
    const transport = fakeTransport({
      paths: { definitionDirs: [], recordsDir: '/w/pipelines' },
      files: {},
      cardRecords: { c1: '/w/home-records/c1' },
      startRun,
    })
    const id = await startCardRun(transport, card('c1'))
    expect(id).toBe('exec-1')
    expect(startRun).toHaveBeenCalledWith(
      'Open_Prs',
      null,
      '/w/home-records/c1/folder',
      'Home: Open PRs',
      undefined,
      '/w/home-records/c1',
    )
  })
})

describe('what a running card shows', () => {
  const event = (
    sequence: number,
    kind: string,
    step: string | null,
    detail: unknown = {},
  ): RunEvent => ({ sequence, kind, step, detail })
  const running = { status: 'running' as const, currentStep: 'Plan' }
  const reading = (file: string) =>
    JSON.stringify({
      type: 'assistant',
      message: {
        content: [{ type: 'tool_use', id: 't1', name: 'Read', input: { file_path: file } }],
      },
    })
  const sessionStarted = (sequence: number, step: string, transcript: string) =>
    event(sequence, 'session.started', step, { attempt: 1, visit: 1, transcript })

  it('names the step while its session has no action', () => {
    const events = [event(1, 'step.started', 'Plan'), sessionStarted(2, 'Plan', '/t/plan.jsonl')]
    const { step, transcript } = cardStep(events, running)
    expect(transcript).toBe('/t/plan.jsonl')
    expect(cardWork(step, readRecordedSession(''))).toEqual({ line: 'Plan', harness: null })
  })

  it("replaces the line with the session's newest action", () => {
    const first = readRecordedSession(reading('/w/a.md'))
    const second = readRecordedSession([reading('/w/a.md'), reading('/w/b.md')].join('\n'))
    expect(cardWork('Plan', first).line).toBe('Reading a.md')
    expect(cardWork('Plan', second)).toEqual({ line: 'Reading b.md', harness: 'Claude' })
  })

  it('gives way to the next visit once a session has finished', () => {
    const events = [
      event(1, 'step.started', 'Plan'),
      sessionStarted(2, 'Plan', '/t/plan.jsonl'),
      event(3, 'session.finished', 'Plan', { attempt: 1, succeeded: true }),
      event(4, 'step.finished', 'Plan'),
      event(5, 'step.started', 'Build'),
    ]
    expect(cardStep(events, running)).toEqual({ step: 'Build', transcript: null })
    const next = [...events, sessionStarted(6, 'Build', '/t/build.jsonl')]
    expect(cardStep(next, running)).toEqual({ step: 'Build', transcript: '/t/build.jsonl' })
  })

  it('reads the line of a running card from its records folder', async () => {
    const record = JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id: 'exec-a',
      pipeline: 'Open_Prs',
      started: '2026-11-07T08:00:00+01:00',
      ended: null,
      status: 'running',
      current_step: 'Plan',
      state: {},
    })
    const events = [event(1, 'step.started', 'Plan'), sessionStarted(2, 'Plan', '/t/plan.jsonl')]
    const transport = fakeTransport({
      paths: { definitionDirs: [], recordsDir: '/w/pipelines' },
      cardRecords: { c1: '/w/home-records/c1' },
      listeningIn: ['/w/home-records/c1/exec-a'],
      files: {
        '/w/home-records/c1/pipelines/exec-a/execution.json': record,
        '/w/home-records/c1/pipelines/exec-a/name': 'Home: Open PRs',
        '/w/home-records/c1/pipelines/exec-a/events.jsonl': events
          .map((e) => JSON.stringify(e))
          .join('\n')
          .concat('\n'),
        '/t/plan.jsonl': reading('/w/notes/Target.md'),
      },
    })
    const read = await readCardRuns(transport, card('c1'))
    expect(read.runs.running?.id).toBe('exec-a')
    expect(read.work).toEqual({ line: 'Reading Target.md', harness: 'Claude' })
  })

  it('has no line for a card with no running run', async () => {
    const transport = fakeTransport({
      paths: { definitionDirs: [], recordsDir: '/w/pipelines' },
      cardRecords: { c1: '/w/home-records/c1' },
      files: {},
    })
    expect((await readCardRuns(transport, card('c1'))).work).toBeNull()
  })
})

describe('how many rows a card has', () => {
  it('counts those of all groups, and only in a list', () => {
    const groups = [
      { heading: 'Mine', rows: [{ title: 'a' }, { title: 'b' }] },
      { heading: null, rows: [{ title: 'c' }] },
    ]
    expect(rowCount({ layout: 'list', groups })).toBe(3)
    expect(rowCount({ layout: 'list', groups: [] })).toBe(0)
    expect(rowCount({ layout: 'tiles', tiles: [] })).toBeNull()
    expect(rowCount({ layout: 'text', markdown: 'Hi.' })).toBeNull()
  })
})
