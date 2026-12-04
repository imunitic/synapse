import { describe, expect, it } from 'vitest'
import type { HomeCard, HomeView } from '../../shared/transport.ts'
import type { ExecutionSummary } from './executions.ts'
import {
  cardInputToSave,
  cardRunName,
  cardRuns,
  cardState,
  cardsToRefresh,
  isStale,
  layOut,
  readFinalResult,
  viewFields,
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

function card(id: string, title = 'Open PRs', view: HomeView = LIST): HomeCard {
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
    expect(misfits).toEqual(['url'])
    expect(laidOut).toEqual({
      layout: 'list',
      groups: [{ heading: 'mine', rows: [{ title: 'Fix', subtitle: 'web' }] }],
    })
  })

  it('gives no rows and one misfit when the items field is missing', () => {
    const { laidOut, misfits } = layOut(LIST, result({ other: [] }))
    expect(laidOut).toEqual({ layout: 'list', groups: [] })
    expect(misfits).toEqual(['prs'])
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
    expect(misfits).toEqual(['stale'])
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
    expect(misfits).toEqual(['tone'])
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
    expect(misfits).toEqual(['build'])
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
    expect(misfits).toEqual(['last_comment'])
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
    expect(misfits).toEqual(['stale_tone'])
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
  const saved: HomeCard = { ...card('c1'), input: { repo: 'synapse' } }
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
