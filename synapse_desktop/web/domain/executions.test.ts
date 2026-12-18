import { describe, expect, it } from 'vitest'
import { fakeTransport } from './fake-transport.ts'
import type { CliBinary, CliResult } from '../../shared/transport.ts'
import {
  type ExecutionSummary,
  keptReasonText,
  listCardExecutions,
  listExecutions,
  parseEvents,
  parseExecution,
  parseRecord,
  pauseOf,
  planCleanup,
  quotaWaitText,
  readExecution,
  readRunName,
  readRunPatch,
  readSummary,
  removeExecutions,
  runLabel,
  runRow,
  setRunName,
  waitOf,
  waitingFor,
} from './executions.ts'
import { formatStartTime } from './format.ts'

// Records written by a real run (the scripted runner).
const COMPLETED =
  '{"format":"synapse-pipeline-execution/v1","id":"exec-04b1adfc","pipeline":"Develop_Feature","started":"2026-11-06T23:42:44+01:00","ended":"2026-11-06T23:42:44+01:00","status":"completed","current_step":null,"state":{"format":"synapse-pipeline-state/v1","pipeline":"Develop_Feature","status":"completed","current_step":"","initial_input":{"task":"add a --verbose flag"},"previous_output":{"outcome":"Approved","summary":"looks good","data":{}},"fired":[1],"steps_run":6,"failure":null}}'
const FAILED =
  '{"format":"synapse-pipeline-execution/v1","id":"exec-07baedc0","pipeline":"Develop_Feature","started":"2026-11-06T23:50:00+01:00","ended":"2026-11-06T23:50:01+01:00","status":"failed","current_step":null,"state":{"format":"synapse-pipeline-state/v1","pipeline":"Develop_Feature","status":"failed","current_step":"Test","initial_input":{"task":"speed up the startup"},"previous_output":{"outcome":"Done","summary":"built it","data":{}},"fired":[0],"steps_run":1,"failure":{"kind":"execution_error","step":"Test","message":"the session ran past its limit","reset":null}}}'

function running(id: string, started: string): string {
  return JSON.stringify({
    format: 'synapse-pipeline-execution/v1',
    id,
    pipeline: 'P',
    started,
    ended: null,
    status: 'running',
    current_step: 'Review',
    state: { steps_run: 2, failure: null },
  })
}

const paths = { definitionDirs: [], recordsDir: '/w/pipelines' }

describe('parseExecution', () => {
  it('reads a completed record', () => {
    expect(parseExecution('exec-04b1adfc', COMPLETED)).toEqual({
      id: 'exec-04b1adfc',
      name: null,
      pipeline: 'Develop_Feature',
      directory: null,
      status: 'completed',
      started: '2026-11-06T23:42:44+01:00',
      ended: '2026-11-06T23:42:44+01:00',
      currentStep: null,
      stepsRun: 6,
      failure: null,
      failureStep: null,
      fired: [1],
      attention: null,
      interactive: null,
      parent: null,
    })
  })

  it('reads the parent and process id of a child run, and no parent without them', () => {
    const record = JSON.parse(COMPLETED)
    const parent = { execution: 'exec-a', step: 'Build', visit: 2 }
    const text = JSON.stringify({ ...record, parent, pid: 4242 })
    expect(parseRecord('exec-04b1adfc', text)).toMatchObject({ parent, pid: 4242 })
    expect(parseExecution('exec-04b1adfc', text)?.parent).toEqual(parent)
    const none = JSON.stringify({ ...record, parent: null, pid: null })
    expect(parseExecution('exec-04b1adfc', none)?.parent).toBeNull()
    expect(parseExecution('exec-04b1adfc', COMPLETED)?.parent).toBeNull()
  })

  it('reads the folder the steps work in, and null when the record does not say', () => {
    const record = JSON.parse(COMPLETED)
    const text = JSON.stringify({ ...record, directory: '/work/widget' })
    expect(parseExecution('exec-04b1adfc', text)?.directory).toBe('/work/widget')
    expect(parseExecution('exec-04b1adfc', COMPLETED)?.directory).toBeNull()
  })

  it('reads the selection of a record, and ignores one that cannot be read', () => {
    const record = JSON.parse(COMPLETED)
    const parse = (selection: unknown) =>
      parseRecord('exec-04b1adfc', JSON.stringify({ ...record, selection }))
    const chosen = { harness: 'Codex', model: 'm', effort: 'high' }
    expect(parse(chosen)?.selection).toEqual(chosen)
    expect(parse({ harness: 'Claude' })?.selection).toEqual({ harness: 'Claude' })
    expect(parse(undefined)?.selection).toBeUndefined()
    // A harness nobody knows, and an effort the harness does not offer: the run is still listed.
    expect(parse({ harness: 'Nope' })).not.toBeNull()
    expect(parse({ harness: 'Nope' })?.selection).toBeUndefined()
    expect(parse({ harness: 'Claude', effort: 'bogus' })?.selection).toBeUndefined()
    expect(
      parseExecution('exec-04b1adfc', JSON.stringify({ ...record, selection: 5 })),
    ).not.toBeNull()
  })

  it('reads whether a run is interactive, and null when the record does not say', () => {
    const record = JSON.parse(COMPLETED)
    const read = (extra: object) =>
      parseExecution('exec-04b1adfc', JSON.stringify({ ...record, ...extra }))
    expect(read({ interactive: true })?.interactive).toBe(true)
    expect(read({ interactive: false })?.interactive).toBe(false)
    expect(read({})?.interactive).toBeNull()
  })

  it('reads whether an interactive run is waiting for a person, and what its agent said', () => {
    const text = JSON.stringify({
      ...JSON.parse(running('exec-a', '2026-11-15T10:00:00+01:00')),
      attention: { state: 'waiting', reason: 'Which color?', since: '2026-11-15T10:00:05+01:00' },
    })
    const summary = parseExecution('exec-a', text)
    expect(summary?.attention).toEqual({
      state: 'waiting',
      reason: 'Which color?',
      since: '2026-11-15T10:00:05+01:00',
      kind: null,
    })
    expect(summary === null ? null : waitingFor(summary)).toBe('Which color?')
    // A run that is working waits for nobody, and neither does one that is not interactive.
    const working = parseExecution(
      'exec-a',
      JSON.stringify({
        ...JSON.parse(text),
        attention: { state: 'running', reason: null, since: '2026-11-15T10:00:05+01:00' },
      }),
    )
    expect(working?.attention?.state).toBe('running')
    expect(working === null ? 'x' : waitingFor(working)).toBeNull()
    const plain = parseExecution('exec-04b1adfc', COMPLETED)
    expect(plain === null ? 'x' : waitingFor(plain)).toBeNull()
  })

  it('says what a run without a terminal waits on, and nothing for an interactive one', () => {
    const record = (interactive: boolean, kind?: string) =>
      JSON.stringify({
        ...JSON.parse(running('exec-a', '2026-11-15T10:00:00+01:00')),
        interactive,
        attention: { state: 'waiting', reason: 'Which color?', since: 't', kind },
      })
    const question = parseExecution('exec-a', record(false, 'question'))
    expect(question?.attention?.kind).toBe('question')
    expect(question === null ? null : waitOf(question)).toEqual({
      kind: 'question',
      text: 'Which color?',
    })
    const edge = parseExecution('exec-a', record(false, 'edge'))
    expect(edge === null ? null : waitOf(edge)).toEqual({ kind: 'edge', text: 'Which color?' })
    for (const kind of ['command', 'steps']) {
      const asked = parseExecution('exec-a', record(false, kind))
      expect(asked === null ? null : waitOf(asked)).toEqual({ kind, text: 'Which color?' })
    }
    // An interactive run is answered in its terminal; Home and the sidebar still show it waits.
    const interactive = parseExecution('exec-a', record(true, 'question'))
    expect(interactive === null ? 'x' : waitOf(interactive)).toBeNull()
    expect(interactive === null ? null : waitingFor(interactive)).toBe('Which color?')
    // A record written before the kind existed parses, and says nothing to answer.
    const old = parseExecution('exec-a', record(false))
    expect(old?.attention?.kind).toBeNull()
    expect(old === null ? 'x' : waitOf(old)).toBeNull()
    // A run that is working, or has ended, waits on nothing.
    if (question === null) return
    expect(waitOf({ ...question, status: 'completed' })).toBeNull()
    expect(
      waitOf({
        ...question,
        attention: { state: 'running', reason: null, since: 't', kind: null },
      }),
    ).toBeNull()
  })

  it('does not say a run waits that has ended or died', () => {
    const waiting = {
      ...JSON.parse(running('exec-a', '2026-11-15T10:00:00+01:00')),
      attention: { state: 'waiting', reason: 'Which?', since: 't' },
    }
    const summary = parseExecution('exec-a', JSON.stringify(waiting))
    expect(summary).not.toBeNull()
    if (summary === null) return
    expect(waitingFor({ ...summary, status: 'interrupted' })).toBeNull()
    expect(waitingFor({ ...summary, status: 'completed' })).toBeNull()
  })

  it('reads the failure of a failed record', () => {
    expect(parseExecution('exec-07baedc0', FAILED)).toMatchObject({
      status: 'failed',
      failure: 'the session ran past its limit',
      failureStep: 'Test',
      fired: [0],
    })
  })

  it('refuses text that is not a record, another format, or another run', () => {
    expect(parseExecution('exec-04b1adfc', '{"half"')).toBeNull()
    expect(parseExecution('exec-04b1adfc', COMPLETED.replace('/v1', '/v2'))).toBeNull()
    expect(parseExecution('exec-other', COMPLETED)).toBeNull()
  })
})

describe('pauseOf', () => {
  const PAUSED = '{"paused":true,"by":"claude","since":"2026-12-17T13:50:00+01:00"}'
  const summary = (attention?: object) => {
    const text = JSON.stringify({
      ...JSON.parse(running('exec-a', '2026-12-17T13:40:00+01:00')),
      attention,
    })
    const parsed = parseExecution('exec-a', text)
    if (parsed === null) throw new Error('the record was not read')
    return parsed
  }
  const held = summary({ state: 'paused', reason: null, since: 't' })

  it('reads a run that holds, which waits for nobody', () => {
    expect(held.attention?.state).toBe('paused')
    expect(waitingFor(held)).toBeNull()
    expect(pauseOf(held, PAUSED)).toBe('held')
  })

  it('says a pause is asked for while the step before it runs', () => {
    expect(pauseOf(summary(), PAUSED)).toBe('asked')
    expect(pauseOf(summary({ state: 'waiting', reason: 'Which?', since: 't' }), PAUSED)).toBe(
      'asked',
    )
  })

  it('is nothing without a request, after resume, for a file that is none, and for a run that is over', () => {
    expect(pauseOf(summary(), null)).toBeNull()
    expect(pauseOf(held, '{"paused":false,"since":"t"}')).toBeNull()
    expect(pauseOf(held, '{"paused"')).toBeNull()
    expect(pauseOf(held, '[]')).toBeNull()
    expect(pauseOf({ ...held, status: 'interrupted' }, PAUSED)).toBeNull()
    expect(pauseOf({ ...held, status: 'completed' }, PAUSED)).toBeNull()
  })
})

describe('a run that waits for a quota', () => {
  const now = new Date(2026, 11, 17, 14, 30)
  const summary = (until?: string) => {
    const text = JSON.stringify({
      ...JSON.parse(running('exec-a', '2026-12-17T13:40:00+01:00')),
      interactive: false,
      attention: { state: 'quota', reason: 'resets 3pm', since: 't', until },
    })
    const parsed = parseExecution('exec-a', text)
    if (parsed === null) throw new Error('the record was not read')
    return parsed
  }
  const today = summary(new Date(2026, 11, 17, 15, 1).toISOString())

  it('is read, and waits for no person', () => {
    expect(today.attention).toMatchObject({
      state: 'quota',
      until: new Date(2026, 11, 17, 15, 1).toISOString(),
    })
    expect(waitingFor(today)).toBeNull()
    expect(waitOf(today)).toBeNull()
    expect(pauseOf(today, null)).toBeNull()
  })

  it('says until when, with the date when that is not today', () => {
    expect(quotaWaitText(today, now)).toBe('Waiting for the quota until 15:01')
    const later = summary(new Date(2026, 11, 20, 9, 5).toISOString())
    expect(quotaWaitText(later, now)).toBe('Waiting for the quota until 20 Dec 09:05')
    expect(quotaWaitText(summary(), now)).toBe('Waiting for the quota')
    expect(quotaWaitText(summary('soon'), now)).toBe('Waiting for the quota')
  })

  it('says nothing for a run that works, has ended or died', () => {
    const working = parseExecution('exec-a', running('exec-a', '2026-12-17T13:40:00+01:00'))
    expect(working === null ? 'x' : quotaWaitText(working, now)).toBeNull()
    expect(quotaWaitText({ ...today, status: 'completed' }, now)).toBeNull()
    expect(quotaWaitText({ ...today, status: 'interrupted' }, now)).toBeNull()
  })

  it('says it first in the details of its row', () => {
    expect(runRow(today, now).details[0]).toBe('Waiting for the quota until 15:01')
  })
})

describe('parseEvents', () => {
  const one = '{"sequence":1,"kind":"run.started","step":"Develop","detail":{"pipeline":"P"}}'
  const two = '{"sequence":2,"kind":"step.started","step":"Develop","detail":null}'

  it('reads one event a line', () => {
    expect(parseEvents(`${one}\n${two}\n`).map((e) => e.sequence)).toEqual([1, 2])
  })

  it('leaves out a last line that has no line feed, which may be half written', () => {
    expect(parseEvents(`${one}\n${two}`).map((e) => e.sequence)).toEqual([1])
  })

  it('leaves out blank lines and lines that are not events', () => {
    expect(parseEvents(`${one}\n\nnot json\n{"kind":"x"}\n${two}\n`)).toHaveLength(2)
  })
})

describe('listExecutions', () => {
  it('is empty without a work directory or records directory', async () => {
    const none = { definitionDirs: [], recordsDir: null }
    expect(await listExecutions(fakeTransport({ paths: none, files: {} }))).toEqual([])
  })

  it('lists newest first, with the status each record and its socket give', async () => {
    const transport = fakeTransport({
      paths,
      listening: ['exec-live'],
      files: {
        '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/pipelines/exec-07baedc0/execution.json': FAILED,
        '/w/pipelines/exec-live/execution.json': running('exec-live', '2026-11-07T08:00:00+01:00'),
        '/w/pipelines/exec-dead/execution.json': running('exec-dead', '2026-11-05T08:00:00+01:00'),
        '/w/pipelines/exec-torn/execution.json': '{"half"',
      },
    })
    const list = await listExecutions(transport)
    expect(list.map((e) => [e.id, e.status])).toEqual([
      ['exec-live', 'running'],
      ['exec-07baedc0', 'failed'],
      ['exec-04b1adfc', 'completed'],
      ['exec-dead', 'interrupted'],
      ['exec-torn', 'incomplete'],
    ])
  })

  it('shows an interactive run that answers on its socket as running, and one that does not as interrupted', async () => {
    const interactive = (id: string) =>
      JSON.stringify({
        ...JSON.parse(running(id, '2026-11-07T08:00:00+01:00')),
        attention: { state: 'running', reason: null, since: '2026-11-07T08:00:00+01:00' },
      })
    const transport = fakeTransport({
      paths,
      listening: ['exec-asking'],
      files: {
        '/w/pipelines/exec-asking/execution.json': interactive('exec-asking'),
        '/w/pipelines/exec-gone/execution.json': interactive('exec-gone'),
      },
    })
    const list = await listExecutions(transport)
    expect(list.map((e) => [e.id, e.status, e.attention?.state])).toEqual([
      ['exec-asking', 'running', 'running'],
      ['exec-gone', 'interrupted', 'running'],
    ])
  })

  it('does not list the runs recorded under a card records folder', async () => {
    const transport = fakeTransport({
      paths,
      files: {
        '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/home-records/c1/pipelines/exec-card/execution.json': COMPLETED.replace(
          'exec-04b1adfc',
          'exec-card',
        ),
      },
    })
    expect((await listExecutions(transport)).map((e) => e.id)).toEqual(['exec-04b1adfc'])
  })

  it('treats a record directory with no summary as incomplete', async () => {
    const transport = fakeTransport({
      paths,
      files: { '/w/pipelines/exec-new/events.jsonl': '' },
    })
    expect((await listExecutions(transport))[0]).toMatchObject({
      id: 'exec-new',
      status: 'incomplete',
    })
  })
})

describe('listCardExecutions', () => {
  it('lists the runs of a card records folder, asking the socket there, and is empty without one', async () => {
    const transport = fakeTransport({
      paths,
      listeningIn: ['/w/home-records/c1/exec-live'],
      files: {
        '/w/home-records/c1/pipelines/exec-live/execution.json': running(
          'exec-live',
          '2026-11-07T08:00:00+01:00',
        ),
        '/w/home-records/c1/pipelines/exec-done/execution.json': COMPLETED.replace(
          'exec-04b1adfc',
          'exec-done',
        ),
      },
    })
    const list = await listCardExecutions(transport, '/w/home-records/c1')
    expect(list.map((e) => [e.id, e.status])).toEqual([
      ['exec-live', 'running'],
      ['exec-done', 'completed'],
    ])
    expect(await listCardExecutions(transport, '/w/home-records/none')).toEqual([])
  })

  it('does not take the socket of the default folder for a card run', async () => {
    const transport = fakeTransport({
      paths,
      listening: ['exec-live'],
      files: {
        '/w/home-records/c1/pipelines/exec-live/execution.json': running(
          'exec-live',
          '2026-11-07T08:00:00+01:00',
        ),
      },
    })
    const list = await listCardExecutions(transport, '/w/home-records/c1')
    expect(list[0]?.status).toBe('interrupted')
  })
})

describe('readExecution', () => {
  it('returns the summary and the events of one record', async () => {
    const transport = fakeTransport({
      paths,
      files: {
        '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/pipelines/exec-04b1adfc/events.jsonl':
          '{"sequence":1,"kind":"run.started","step":"Develop","detail":null}\n',
      },
    })
    const record = await readExecution(transport, 'exec-04b1adfc')
    expect(record.summary.status).toBe('completed')
    expect(record.events).toHaveLength(1)
  })

  it('returns the pause that was asked for, and none without the file', async () => {
    const files = {
      '/w/pipelines/exec-live/execution.json': running('exec-live', '2026-12-17T13:40:00+01:00'),
    }
    const listening = ['exec-live']
    const plain = fakeTransport({ paths, listening, files })
    expect((await readExecution(plain, 'exec-live')).pause).toBeNull()
    const pause = { '/w/pipelines/exec-live/pause.json': '{"paused":true,"since":"t"}' }
    const paused = fakeTransport({ paths, listening, files: { ...files, ...pause } })
    expect((await readExecution(paused, 'exec-live')).pause).toBe('asked')
  })

  it('returns no events when the file is missing', async () => {
    const transport = fakeTransport({
      paths,
      files: { '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED },
    })
    expect((await readExecution(transport, 'exec-04b1adfc')).events).toEqual([])
  })

  it('reads a card run from its records folder and not from the default one', async () => {
    const transport = fakeTransport({
      paths,
      files: {
        '/w/home-records/card/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/home-records/card/pipelines/exec-04b1adfc/events.jsonl':
          '{"sequence":1,"kind":"run.started","step":"Develop","detail":null}\n',
      },
    })
    const record = await readExecution(transport, 'exec-04b1adfc', '/w/home-records/card')
    expect(record.summary.status).toBe('completed')
    expect(record.events).toHaveLength(1)
    expect((await readExecution(transport, 'exec-04b1adfc')).summary.status).not.toBe('completed')
  })
})

describe('run names', () => {
  it('reads the name from the record and trims it', async () => {
    const transport = fakeTransport({
      paths,
      files: {
        '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/pipelines/exec-04b1adfc/name': '  Fix login \n',
      },
    })
    expect((await readSummary(transport, 'exec-04b1adfc')).name).toBe('Fix login')
  })

  it('gives no name when the name file is missing or empty', async () => {
    const transport = fakeTransport({
      paths,
      files: {
        '/w/pipelines/exec-04b1adfc/execution.json': COMPLETED,
        '/w/pipelines/exec-07baedc0/execution.json': FAILED,
        '/w/pipelines/exec-07baedc0/name': '   ',
      },
    })
    expect((await readSummary(transport, 'exec-04b1adfc')).name).toBeNull()
    expect((await readSummary(transport, 'exec-07baedc0')).name).toBeNull()
  })

  it('labels a named run with its name, and the pipeline and start under it', () => {
    const run = parseExecution('exec-04b1adfc', COMPLETED) as ExecutionSummary
    const start = formatStartTime('2026-11-06T23:42:44+01:00')
    expect(runLabel({ ...run, name: 'Fix login' })).toEqual({
      title: 'Fix login',
      note: `Develop_Feature · ${start}`,
    })
  })

  it('labels an unnamed run with the pipeline and start, and no note', () => {
    const run = parseExecution('exec-04b1adfc', COMPLETED) as ExecutionSummary
    const start = formatStartTime('2026-11-06T23:42:44+01:00')
    expect(runLabel(run)).toEqual({ title: `Develop_Feature · ${start}`, note: null })
    expect(runLabel({ ...run, pipeline: null }).title).toBe(`unknown pipeline · ${start}`)
  })
})

// A transport whose CLI records each call and answers with `answer`.
function cliTransport(answer: (args: readonly string[]) => CliResult) {
  const calls: (readonly string[])[] = []
  const transport = fakeTransport({
    paths,
    files: {},
    cli: (_binary: CliBinary, args) => {
      calls.push(args)
      return answer(args)
    },
  })
  return { transport, calls }
}

function cleanupAnswer(removed: string[], kept: { id: string; reason: string }[] = []): CliResult {
  const document = { format: 'synapse-pipeline-cleanup/v1', dry_run: false, removed, kept }
  return { code: kept.length > 0 ? 1 : 0, stdout: JSON.stringify(document), stderr: '' }
}

describe('setRunName', () => {
  it('names a run', async () => {
    const { transport, calls } = cliTransport(() => ({ code: 0, stdout: '', stderr: '' }))
    await setRunName(transport, 'exec-a', '  Second try ')
    expect(calls).toEqual([['name', 'exec-a', 'Second try']])
  })

  it('clears the name when the name is empty', async () => {
    const { transport, calls } = cliTransport(() => ({ code: 0, stdout: '', stderr: '' }))
    await setRunName(transport, 'exec-a', '   ')
    expect(calls).toEqual([['name', 'exec-a']])
  })

  it('throws with what the engine said when it refuses', async () => {
    const { transport } = cliTransport(() => ({
      code: 1,
      stdout: '',
      stderr: 'error: no execution exec-a\n',
    }))
    await expect(setRunName(transport, 'exec-a', 'x')).rejects.toThrow('error: no execution exec-a')
  })
})

describe('removeExecutions', () => {
  it('sends 65 ids in three batches and merges what they answer', async () => {
    const ids = Array.from({ length: 65 }, (_, i) => `exec-${i}`)
    const { transport, calls } = cliTransport((args) => {
      const batch = args.slice(3)
      return batch.includes('exec-64')
        ? cleanupAnswer(
            batch.filter((id) => id !== 'exec-64'),
            [{ id: 'exec-64', reason: 'running' }],
          )
        : cleanupAnswer([...batch])
    })
    const result = await removeExecutions(transport, ids)
    expect(calls.map((c) => c.length - 3)).toEqual([30, 30, 5])
    expect(calls.every((c) => c.slice(0, 3).join(' ') === 'cleanup --format json')).toBe(true)
    expect(result.removed).toEqual(ids.slice(0, 64))
    expect(result.kept).toEqual([{ id: 'exec-64', reason: 'running' }])
  })

  it('throws with the stderr text when the answer is not JSON', async () => {
    const { transport } = cliTransport(() => ({
      code: 2,
      stdout: 'usage: ...',
      stderr: 'error: unknown option',
    }))
    await expect(removeExecutions(transport, ['exec-a'])).rejects.toThrow('error: unknown option')
  })
})

describe('keptReasonText', () => {
  it('says each reason the engine gives in words', () => {
    expect(keptReasonText('running')).toBe('running')
    expect(keptReasonText('not_found')).toBe('not found')
    expect(keptReasonText('cannot_remove')).toBe('cannot be removed')
  })

  it('shows a reason it does not know as the engine wrote it', () => {
    expect(keptReasonText('too_recent')).toBe('too_recent')
  })
})

describe('planCleanup', () => {
  it('asks for a dry run of the age cleanup, and of the cleanup of every finished run', async () => {
    const { transport, calls } = cliTransport(() => cleanupAnswer(['exec-old']))
    expect(await planCleanup(transport, { kind: 'olderThan', days: 7 })).toEqual({
      removed: ['exec-old'],
      kept: [],
    })
    await planCleanup(transport, { kind: 'all' })
    expect(calls).toEqual([
      ['cleanup', '--older-than', '7d', '--dry-run', '--format', 'json'],
      ['cleanup', '--all', '--dry-run', '--format', 'json'],
    ])
  })
})

describe('the row of a run in the sidebar', () => {
  const start = formatStartTime('2026-11-06T23:42:44+01:00')
  const run: ExecutionSummary = {
    ...(parseExecution('exec-04b1adfc', COMPLETED) as ExecutionSummary),
    interactive: true,
    currentStep: 'Review',
  }

  it('is the pipeline, with the start time, the kind of run and the step under it', () => {
    expect(runRow({ ...run, name: null })).toEqual({
      title: 'Develop_Feature',
      details: [start, 'interactive', 'Review'],
    })
  })

  it('is the name of a named run, with the pipeline first under it', () => {
    expect(runRow({ ...run, name: 'Fix login', interactive: false, currentStep: null })).toEqual({
      title: 'Fix login',
      details: ['Develop_Feature', start, 'autonomous'],
    })
  })

  it('leaves out what is not known', () => {
    expect(
      runRow({
        ...run,
        name: null,
        pipeline: null,
        started: null,
        interactive: null,
        currentStep: null,
      }),
    ).toEqual({ title: 'unknown pipeline', details: [] })
  })

  it('says which run and step a child run is part of', () => {
    const parent = { execution: 'exec-a', step: 'Build', visit: 1 }
    expect(runRow({ ...run, name: null, parent })).toEqual({
      title: 'Develop_Feature',
      details: [start, 'interactive', 'Review', 'part of exec-a · Build'],
    })
  })
})

describe('readRunPatch', () => {
  const read = (files: Record<string, string>) =>
    readRunPatch(fakeTransport({ paths, files }), 'exec-1')

  it('is the patch the run saved, an empty one included', async () => {
    expect(await read({ '/w/pipelines/exec-1/patches/run.patch': 'diff' })).toBe('diff')
    expect(await read({ '/w/pipelines/exec-1/patches/run.patch': '' })).toBe('')
  })

  it('is null while the run has saved none, whatever its steps have', async () => {
    expect(await read({ '/w/pipelines/exec-1/patches/1-Work-1.patch': 'diff' })).toBeNull()
    expect(await read({ '/w/pipelines/exec-1/execution.json': '{}' })).toBeNull()
  })
})

describe("a card's run records", () => {
  const records = '/w/home-records/card'
  const run = `${records}/pipelines/exec-04b1adfc`
  const transport = fakeTransport({
    paths,
    files: {
      [`${run}/execution.json`]: COMPLETED,
      [`${run}/name`]: 'Card run\n',
      [`${run}/patches/run.patch`]: 'diff',
    },
  })

  it('has its name read from the card folder, and none from the default one', async () => {
    expect(await readRunName(transport, 'exec-04b1adfc', records)).toBe('Card run')
    expect(await readRunName(transport, 'exec-04b1adfc')).toBeNull()
  })

  it('has its saved changes read from the card folder, and none from the default one', async () => {
    expect(await readRunPatch(transport, 'exec-04b1adfc', records)).toBe('diff')
    expect(await readRunPatch(transport, 'exec-04b1adfc')).toBeNull()
  })

  it('has its summary read from the card folder', async () => {
    expect((await readSummary(transport, 'exec-04b1adfc', records)).status).toBe('completed')
  })
})
