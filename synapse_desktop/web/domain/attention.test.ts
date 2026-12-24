import { describe, expect, it } from 'vitest'
import { defaultHomeLayout } from '../../shared/calls.ts'
import type { AppConfig, Integration } from '../../shared/transport.ts'
import {
  attentionFailures,
  attentionGroups,
  isSettled,
  showsAttention,
  type AttentionInputs,
} from './attention.ts'
import type { ExecutionSummary } from './executions.ts'

const NOW = new Date('2026-11-08T12:00:00Z')

const config = (workDir: string | null): AppConfig => ({
  workDir,
  definitionPaths: [],
  defaultHarness: null,
  defaultModels: {},
  defaultEfforts: {},
  env: {},
  recentVaults: [],
  terminalFolder: null,
  homeCards: [],
  homeLayout: defaultHomeLayout,
  homeColumns: 'left-wider',
  homeRefreshHours: 2,
  appFont: null,
  terminalFont: null,
  appFontSize: 18,
  terminalFontSize: 15,
  fontScale: 100,
  notifyWhenWaiting: true,
  brainGlow: true,
})

function run(
  id: string,
  state: ExecutionSummary['status'],
  started: string | null,
  extra: Partial<ExecutionSummary> = {},
): ExecutionSummary {
  return {
    id,
    pipeline: 'Ship',
    directory: null,
    status: state,
    started,
    ended: null,
    currentStep: null,
    stepsRun: null,
    failure: null,
    failureStep: null,
    fired: [],
    attention: null,
    interactive: null,
    parent: null,
    name: null,
    ...extra,
  }
}

const quiet: AttentionInputs = {
  config: { status: 'ready', data: config('/work') },
  runs: { status: 'ready', data: [] },
  integrations: { status: 'ready', data: [] },
  now: NOW,
}

describe('what needs attention', () => {
  it('is nothing when everything is fine', () => {
    expect(attentionGroups(quiet)).toEqual([])
    expect(isSettled(quiet)).toBe(true)
  })

  it('names a harness whose hook program is gone, and leaves what is not set up to the setup card', () => {
    const groups = attentionGroups({
      ...quiet,
      config: { status: 'ready', data: config(null) },
      integrations: {
        status: 'ready',
        data: [
          { harness: 'Claude', state: 'broken', hook: '/gone/synapse-hook', version: null },
          { harness: 'Codex', state: 'absent', hook: null, version: null },
        ] as Integration[],
      },
    })
    expect(groups.map((g) => g.key)).toEqual(['harnesses'])
    expect(groups[0]?.items.map((i) => [i.label, i.target])).toEqual([
      [
        'Claude Code names a hook program that is gone',
        { kind: 'settings', section: 'integrations' },
      ],
    ])
  })

  it('lists the runs that failed lately, newest first as given, and not older ones', () => {
    const groups = attentionGroups({
      ...quiet,
      runs: {
        status: 'ready',
        data: [
          run('a', 'failed', '2026-11-07T10:00:00Z', { failure: 'exit 1', failureStep: 'Build' }),
          run('b', 'failed', '2026-11-06T10:00:00Z'),
          run('c', 'completed', '2026-11-07T10:00:00Z'),
          run('d', 'failed', '2026-10-01T10:00:00Z'),
          run('e', 'running', '2026-11-08T11:00:00Z'),
          run('f', 'incomplete', null),
        ],
      },
    })
    const items = groups.find((g) => g.key === 'runs')?.items ?? []
    expect(items.map((i) => [i.label, i.detail, i.target])).toEqual([
      ['Ship failed', 'Build: exit 1', { kind: 'execution', id: 'a' }],
      ['Ship failed', null, { kind: 'execution', id: 'b' }],
    ])
  })

  it('lists the interrupted runs of the last 30 days with the step they were in, and only there', () => {
    const groups = attentionGroups({
      ...quiet,
      runs: {
        status: 'ready',
        data: [
          run('a', 'interrupted', '2026-11-07T10:00:00Z', { currentStep: 'Build' }),
          run('b', 'interrupted', '2026-10-10T10:00:00Z'),
          run('c', 'interrupted', '2026-10-08T10:00:00Z'),
        ],
      },
    })
    expect(groups.map((g) => [g.key, g.title])).toEqual([['interrupted', 'Interrupted runs']])
    expect(groups[0]?.items.map((i) => [i.label, i.detail, i.target])).toEqual([
      ['Ship was interrupted', 'In the step Build', { kind: 'execution', id: 'a' }],
      ['Ship was interrupted', null, { kind: 'execution', id: 'b' }],
    ])
  })

  it('lists every interrupted run, however many there are', () => {
    const many = Array.from({ length: 13 }, (_, i) =>
      run(`r${i}`, 'interrupted', '2026-11-07T10:00:00Z'),
    )
    const groups = attentionGroups({ ...quiet, runs: { status: 'ready', data: many } })
    expect(groups[0]?.items).toHaveLength(13)
  })

  it('leaves an interrupted run that another run started with the runs that went wrong', () => {
    const child = run('a', 'interrupted', '2026-11-07T10:00:00Z', {
      parent: { execution: 'exec-p', step: 'Build', visit: 1 },
    })
    const groups = attentionGroups({ ...quiet, runs: { status: 'ready', data: [child] } })
    expect(groups.map((g) => g.key)).toEqual(['runs'])
  })

  it('puts interrupted runs directly after the runs that wait, before the harnesses', () => {
    const groups = attentionGroups({
      ...quiet,
      integrations: {
        status: 'ready',
        data: [{ harness: 'Claude', state: 'broken', hook: '/x', version: null }] as Integration[],
      },
      runs: {
        status: 'ready',
        data: [
          run('a', 'failed', '2026-11-07T10:00:00Z'),
          run('b', 'interrupted', '2026-11-07T10:00:00Z'),
          run('c', 'running', '2026-11-07T10:00:00Z', {
            attention: { state: 'waiting', reason: 'Which?', since: '', kind: null },
          }),
        ],
      },
    })
    expect(groups.map((g) => g.key)).toEqual(['waiting', 'interrupted', 'harnesses', 'runs'])
  })

  it('shows at most ten runs and says how many more there are', () => {
    const many = Array.from({ length: 13 }, (_, i) =>
      run(`r${i}`, 'failed', '2026-11-07T10:00:00Z'),
    )
    const items =
      attentionGroups({ ...quiet, runs: { status: 'ready', data: many } })[0]?.items ?? []
    expect(items).toHaveLength(11)
    expect(items.at(-1)?.label).toBe('and 3 more')
  })

  it('puts a run that waits for a person first, with what its agent asked', () => {
    const waiting = run('exec-w', 'running', '2026-11-15T10:00:00+01:00', {
      attention: {
        state: 'waiting',
        reason: 'Which color?',
        since: '2026-11-15T10:00:05+01:00',
        kind: null,
      },
    })
    const working = run('exec-x', 'running', '2026-11-15T10:00:00+01:00', {
      attention: { state: 'running', reason: null, since: '2026-11-15T10:00:05+01:00', kind: null },
    })
    const groups = attentionGroups({
      ...quiet,
      runs: { status: 'ready', data: [waiting, working] },
    })
    expect(groups.map((g) => g.key)).toEqual(['waiting'])
    expect(groups[0]?.items).toEqual([
      {
        key: 'waiting:exec-w',
        id: null,
        label: 'Ship is waiting for you',
        detail: 'Which color?',
        target: { kind: 'execution', id: 'exec-w' },
      },
    ])
  })

  it('puts harnesses before runs', () => {
    const groups = attentionGroups({
      ...quiet,
      integrations: {
        status: 'ready',
        data: [{ harness: 'Claude', state: 'broken', hook: '/x', version: null }] as Integration[],
      },
      runs: { status: 'ready', data: [run('a', 'failed', '2026-11-07T10:00:00Z')] },
    })
    expect(groups.map((g) => g.key)).toEqual(['harnesses', 'runs'])
  })

  it('says nothing of a source that is still loading, and names one that failed', () => {
    const inputs: AttentionInputs = {
      ...quiet,
      integrations: { status: 'loading' },
      runs: { status: 'failed', error: 'no work directory' },
    }
    expect(attentionGroups(inputs)).toEqual([])
    expect(isSettled(inputs)).toBe(false)
    expect(attentionFailures(inputs)).toEqual([{ source: 'the runs', error: 'no work directory' }])
  })
  it('the notice shows once every source has answered and there is something to say', () => {
    const waiting = run('exec-w', 'running', '2026-11-08T10:00:00Z', {
      attention: { state: 'waiting', reason: 'Which?', since: '', kind: null },
    })
    const withGroup: AttentionInputs = { ...quiet, runs: { status: 'ready', data: [waiting] } }
    expect(showsAttention({ ...withGroup, integrations: { status: 'loading' } })).toBe(false)
    expect(showsAttention(quiet)).toBe(false)
    expect(showsAttention(withGroup)).toBe(true)
    expect(showsAttention({ ...quiet, runs: { status: 'failed', error: 'no folder' } })).toBe(true)
  })
})
