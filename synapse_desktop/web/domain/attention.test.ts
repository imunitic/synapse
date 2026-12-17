import { describe, expect, it } from 'vitest'
import { defaultHomeLayout } from '../../shared/calls.ts'
import type { AppConfig, CliResult, Integration, Transport } from '../../shared/transport.ts'
import {
  attentionFailures,
  attentionGroups,
  isSettled,
  loadVaultAttention,
  vaultGroups,
  type AttentionInputs,
  type VaultAttention,
} from './attention.ts'
import type { ExecutionSummary } from './executions.ts'

function transportAnswering(result: CliResult): { transport: Transport; calls: unknown[][] } {
  const calls: unknown[][] = []
  const transport = {
    cli: (...args: unknown[]) => {
      calls.push(args)
      return Promise.resolve(result)
    },
  } as unknown as Transport
  return { transport, calls }
}

const status = {
  format: 'synapse-status/v1',
  vault: '/v',
  clear: false,
  categories: [
    {
      key: 'discussing',
      title: 'Discussing',
      items: [{ path: 'designs/a.md', id: 'p-1', title: 'Talk' }],
    },
    { key: 'ready_uncompiled', title: 'Ready, not yet compiled', items: [] },
    {
      key: 'open_questions',
      title: 'Open questions',
      items: [
        { path: 'designs/b.md', id: 'p-2', title: 'Asks', compiled_task: null },
        { path: 'designs/c.md', id: null, title: 'Going', compiled_task: 'Going task' },
      ],
    },
    {
      key: 'in_progress',
      title: 'In progress (unchecked items)',
      items: [{ path: 'tasks/t.md', id: 'p-3', title: 'Work', unchecked: 4 }],
    },
    { key: 'awaiting_review', title: 'Awaiting review', items: [] },
  ],
}

describe('the vault report', () => {
  it('is read from synapse status as JSON', async () => {
    const { transport, calls } = transportAnswering({
      code: 0,
      stdout: JSON.stringify(status),
      stderr: '',
    })
    const result = await loadVaultAttention(transport)
    expect(calls[0]).toEqual(['synapse', ['status', '--format', 'json']])
    expect(result.configured).toBe(true)
    expect(result.configured && result.categories).toHaveLength(5)
  })

  it('says no vault is configured when synapse does', async () => {
    const { transport } = transportAnswering({
      code: 1,
      stdout: '',
      stderr: 'synapse-status: no vault\n',
    })
    expect(await loadVaultAttention(transport)).toEqual({ configured: false })
  })

  it('fails with the reason when it cannot be read', async () => {
    await expect(
      loadVaultAttention(transportAnswering({ code: 1, stdout: '', stderr: 'boom\n' }).transport),
    ).rejects.toThrow('boom')
    await expect(
      loadVaultAttention(transportAnswering({ code: 0, stdout: 'not json', stderr: '' }).transport),
    ).rejects.toThrow('did not answer JSON')
    await expect(
      loadVaultAttention(
        transportAnswering({ code: 0, stdout: '{"format":"other/v9"}', stderr: '' }).transport,
      ),
    ).rejects.toThrow('form this app does not know')
  })
})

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
  homeRefreshHours: 2,
  appFont: null,
  terminalFont: null,
  appFontSize: 18,
  terminalFontSize: 15,
  fontScale: 100,
  notifyWhenWaiting: true,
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
  vault: { status: 'ready', data: { configured: true, vault: '/v', categories: [] } },
  runs: { status: 'ready', data: [] },
  integrations: { status: 'ready', data: [] },
  now: NOW,
}

const vaultReady = (data: VaultAttention): AttentionInputs['vault'] => ({ status: 'ready', data })

describe('the groups of the vault', () => {
  it('are the categories that have items, in the order the status gives them, with their notes', () => {
    const groups = vaultGroups({
      configured: true,
      vault: '/v',
      categories: status.categories,
    })
    expect(groups.map((g) => g.key)).toEqual(
      status.categories.filter((c) => c.items.length > 0).map((c) => `vault:${c.key}`),
    )
    const first = groups[0]?.items[0]
    expect(first).toMatchObject({ id: 'p-1', label: 'Talk', target: { kind: 'note' } })
  })

  it('are none for a vault that is not set', () => {
    expect(vaultGroups({ configured: false })).toEqual([])
  })
})

describe('what needs attention', () => {
  it('is nothing when everything is fine', () => {
    expect(attentionGroups(quiet)).toEqual([])
    expect(isSettled(quiet)).toBe(true)
  })

  it('names a harness whose hook program is gone, and leaves what is not set up to the setup card', () => {
    const groups = attentionGroups({
      ...quiet,
      config: { status: 'ready', data: config(null) },
      vault: vaultReady({ configured: false }),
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

  it("takes the vault's categories that have items, with their id, title and what they carry", () => {
    const groups = attentionGroups({
      ...quiet,
      vault: vaultReady({ configured: true, vault: '/v', categories: status.categories }),
    })
    expect(groups.map((g) => g.title)).toEqual([
      'Discussing',
      'Open questions',
      'In progress (unchecked items)',
    ])
    expect(groups[1]?.items.map((i) => [i.id, i.label, i.detail])).toEqual([
      ['p-2', 'Asks', 'Not compiled'],
      [null, 'Going', 'Compiled task: Going task'],
    ])
    expect(groups[2]?.items[0]).toMatchObject({ id: 'p-3', label: 'Work', detail: '4 unchecked' })
    expect(groups[0]?.items[0]?.target).toEqual({ kind: 'note', path: 'designs/a.md' })
    expect(groups[2]?.items[0]?.target).toEqual({ kind: 'note', path: 'tasks/t.md' })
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

  it('puts harnesses before runs before the vault', () => {
    const groups = attentionGroups({
      ...quiet,
      integrations: {
        status: 'ready',
        data: [{ harness: 'Claude', state: 'broken', hook: '/x', version: null }] as Integration[],
      },
      runs: { status: 'ready', data: [run('a', 'failed', '2026-11-07T10:00:00Z')] },
      vault: vaultReady({ configured: true, vault: '/v', categories: status.categories }),
    })
    expect(groups.map((g) => g.key).slice(0, 3)).toEqual(['harnesses', 'runs', 'vault:discussing'])
  })

  it('says nothing of a source that is still loading, and names one that failed', () => {
    const inputs: AttentionInputs = {
      ...quiet,
      vault: { status: 'loading' },
      runs: { status: 'failed', error: 'no work directory' },
    }
    expect(attentionGroups(inputs)).toEqual([])
    expect(isSettled(inputs)).toBe(false)
    expect(attentionFailures(inputs)).toEqual([{ source: 'the runs', error: 'no work directory' }])
  })
})
