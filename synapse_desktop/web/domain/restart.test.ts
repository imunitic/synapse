import { describe, expect, it, vi } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import type { ExecutionStatus } from './executions.ts'
import { fakeTransport, type FakeWorld } from './fake-transport.ts'
import { canContinue, canRestart, restartRun } from './restart.ts'

describe('whether a run can be restarted', () => {
  it.each<[ExecutionStatus, boolean]>([
    ['completed', true],
    ['failed', true],
    ['interrupted', true],
    ['running', false],
    ['incomplete', false],
  ])('a %s run: %s, and never while a terminal runs it', (status, offered) => {
    expect(canRestart(status, false)).toBe(offered)
    expect(canRestart(status, true)).toBe(false)
  })
})

describe('whether a run can be continued', () => {
  it.each<[ExecutionStatus, boolean]>([
    ['failed', true],
    ['interrupted', true],
    ['completed', false],
    ['running', false],
    ['incomplete', false],
  ])('a %s run: %s, and never while a terminal runs it', (status, offered) => {
    expect(canContinue(status, false)).toBe(offered)
    expect(canContinue(status, true)).toBe(false)
  })
})

describe('restarting a run', () => {
  const paths = { definitionDirs: [], recordsDir: '/w/pipelines' }
  const record = '/w/pipelines/exec-old/execution.json'
  const input = { task: 'add a --verbose flag' }
  const passed: CliResult = { code: 0, stdout: 'pipeline P\n', stderr: '' }

  // The text of the old run's record, with these members changed; an undefined one is left out.
  function recordText(changes: Record<string, unknown> = {}, state: object = {}): string {
    return JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id: 'exec-old',
      pipeline: 'P',
      directory: '/work/repo',
      started: '2026-11-07T08:00:00+01:00',
      ended: '2026-11-07T08:01:00+01:00',
      status: 'failed',
      current_step: null,
      // The record's own word on its terminal does not decide how the new run starts.
      interactive: false,
      state: { initial_input: input, ...state },
      ...changes,
    })
  }

  // An app with the old run's record, and an engine that answers the two checks as told.
  function world(
    options: {
      files?: Record<string, string>
      inputCheck?: CliResult
      // A thrown error stands for a call that failed.
      interactiveCheck?: CliResult | Error
      startRun?: Transport['startRun']
    } = {},
  ) {
    const files = options.files ?? {
      [record]: recordText(),
      '/w/pipelines/exec-old/name': 'Fix login\n',
    }
    const cli = vi.fn<NonNullable<FakeWorld['cli']>>((_binary, args) => {
      if (args.includes('--input')) return options.inputCheck ?? passed
      const answer = options.interactiveCheck ?? passed
      if (answer instanceof Error) throw answer
      return answer
    })
    const startRun = vi.fn<Transport['startRun']>(
      options.startRun ?? (() => Promise.resolve({ executionId: 'exec-new' })),
    )
    const held = new Map<string, string>()
    const storage = {
      setItem: (key: string, value: string) => void held.set(key, value),
      removeItem: (key: string) => void held.delete(key),
    }
    const startInteractive = vi.fn()
    const transport = fakeTransport({ paths, files, cli, startRun })
    return {
      cli,
      startRun,
      startInteractive,
      held,
      files,
      restart: () => restartRun(transport, storage, 'exec-old', startInteractive),
    }
  }

  const noTerminal: CliResult = {
    code: 1,
    stdout: '',
    stderr: 'step Review cannot run interactively\n',
  }

  it('hands the pipeline, input, folder and name of the record to a terminal', async () => {
    const w = world()
    const before = { ...w.files }
    await expect(w.restart()).resolves.toBeNull()
    expect(w.startInteractive.mock.calls).toEqual([
      ['P', input, '/work/repo', 'Fix login', undefined],
    ])
    expect(w.startRun).not.toHaveBeenCalled()
    expect(w.cli.mock.calls).toEqual([
      ['synapse-pipeline', ['check', 'P', '--input', '-'], { stdin: JSON.stringify(input) }],
      ['synapse-pipeline', ['check', 'P', '--interactive'], undefined],
    ])
    expect([...w.held]).toEqual([['run-folder:P', '/work/repo']])
    expect(w.files).toEqual(before)
  })

  it('restarts with the selection of the record, in a terminal, and checks with its flags', async () => {
    const selection = { harness: 'Codex', model: 'm', effort: 'high' }
    const w = world({ files: { [record]: recordText({ selection }) } })
    await expect(w.restart()).resolves.toBeNull()
    expect(w.startInteractive.mock.calls).toEqual([
      ['P', input, '/work/repo', undefined, selection],
    ])
    const flags = ['--harness', 'codex', '--model', 'm', '--effort', 'high']
    expect(w.cli.mock.calls.map((call) => call[1])).toEqual([
      ['check', 'P', '--input', '-', ...flags],
      ['check', 'P', '--interactive', ...flags],
    ])
  })

  it('restarts with the selection of the record without a terminal', async () => {
    const selection = { harness: 'Claude' }
    const w = world({
      files: { [record]: recordText({ selection }) },
      interactiveCheck: noTerminal,
    })
    await expect(w.restart()).resolves.toBe('exec-new')
    expect(w.startRun.mock.calls).toEqual([['P', input, '/work/repo', undefined, selection]])
    expect(w.cli.mock.calls[0]?.[1]).toEqual(['check', 'P', '--input', '-', '--harness', 'claude'])
  })

  it('restarts with no selection when the record has none or an unreadable one', async () => {
    for (const selection of [undefined, { harness: 'Nope' }]) {
      const w = world({ files: { [record]: recordText({ selection }) } })
      await w.restart()
      expect(w.startInteractive.mock.calls).toEqual([
        ['P', input, '/work/repo', undefined, undefined],
      ])
      expect(w.cli.mock.calls[0]?.[1]).toEqual(['check', 'P', '--input', '-'])
    }
  })

  it('starts a pipeline that cannot run in a terminal without one, and gives its id', async () => {
    const w = world({ interactiveCheck: noTerminal })
    await expect(w.restart()).resolves.toBe('exec-new')
    expect(w.startRun.mock.calls).toEqual([['P', input, '/work/repo', 'Fix login', undefined]])
    expect(w.startInteractive).not.toHaveBeenCalled()
    expect([...w.held]).toEqual([['run-folder:P', '/work/repo']])
  })

  it('starts without a terminal when the check for one failed', async () => {
    const w = world({ interactiveCheck: new Error('the host is gone') })
    await expect(w.restart()).resolves.toBe('exec-new')
    expect(w.startRun).toHaveBeenCalledOnce()
    expect(w.startInteractive).not.toHaveBeenCalled()
  })

  it.each([
    ['null', recordText({}, { initial_input: null })],
    ['absent', recordText({}, { initial_input: undefined })],
  ])('passes on no input when it is %s, and no name', async (_, text) => {
    const files = { [record]: text }
    const inTerminal = world({ files })
    await inTerminal.restart()
    expect(inTerminal.startInteractive.mock.calls).toEqual([
      ['P', undefined, '/work/repo', undefined, undefined],
    ])
    expect(inTerminal.cli.mock.calls[0]?.[2]).toEqual({ stdin: 'null' })

    const without = world({ files, interactiveCheck: noTerminal })
    await without.restart()
    expect(without.startRun.mock.calls).toEqual([['P', null, '/work/repo', undefined, undefined]])
  })

  it('passes on an input that is false as it is', async () => {
    const w = world({ files: { [record]: recordText({}, { initial_input: false }) } })
    await w.restart()
    expect(w.startInteractive.mock.calls[0]?.[1]).toBe(false)
  })

  it.each<[string, Parameters<typeof world>[0], string]>([
    ['there is no record', { files: {} }, 'the record of exec-old could not be read'],
    [
      'the record is half written',
      { files: { [record]: '{"half"' } },
      'the record of exec-old could not be read',
    ],
    [
      'the record names no folder',
      { files: { [record]: recordText({ directory: undefined }) } },
      'the record of exec-old names no folder',
    ],
    [
      'the folder of the record is blank',
      { files: { [record]: recordText({ directory: '  ' }) } },
      'the record of exec-old names no folder',
    ],
    [
      'the engine refuses the pipeline or its input',
      {
        inputCheck: {
          code: 2,
          stdout: '',
          stderr: 'warning: odd\nerror: task is missing\nerror: size is not a number\n',
        },
      },
      'task is missing size is not a number',
    ],
  ])('says why and starts nothing when %s', async (_, options, why) => {
    const w = world(options)
    await expect(w.restart()).rejects.toThrow(new Error(why))
    expect(w.startInteractive).not.toHaveBeenCalled()
    expect(w.startRun).not.toHaveBeenCalled()
    expect(w.held.size).toBe(0)
  })

  it('throws on why a run without a terminal was refused', async () => {
    const w = world({
      interactiveCheck: noTerminal,
      startRun: () => Promise.reject(new Error('the folder /work/repo does not exist')),
    })
    await expect(w.restart()).rejects.toThrow('the folder /work/repo does not exist')
    expect([...w.held]).toEqual([['run-folder:P', '/work/repo']])
  })
})
