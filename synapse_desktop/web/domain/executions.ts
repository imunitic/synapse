// The runs of the work directory: each has a record directory, and a socket
// while it goes.

import { z } from 'zod'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { runSelectionSchema } from '../../shared/calls.ts'
import { formatStartTime, formatTimeOfDay } from './format.ts'

// What a run without a terminal waits on: a step's question, an edge marked Ask, a command that
// runs very long, or more steps than the run may take.
const waitKindSchema = z.enum(['question', 'edge', 'command', 'steps'])

// What a waiting run waits on.
export type WaitKind = z.infer<typeof waitKindSchema>

// `execution.json`, as the pipeline writes it. The state is the run's own
// document; only what the lists show is named here.
const executionSchema = z.object({
  format: z.literal('synapse-pipeline-execution/v1'),
  id: z.string(),
  pipeline: z.string(),
  // The folder the steps work in, when the run was told it.
  directory: z.string().optional(),
  // The harness, model and effort the run used for every step; one that cannot be read counts as none.
  selection: runSelectionSchema.optional().catch(undefined),
  started: z.string(),
  ended: z.string().nullable(),
  status: z.enum(['running', 'completed', 'failed']),
  current_step: z.string().nullable(),
  // Whether the run has a terminal; absent from records written before the field existed.
  interactive: z.boolean().optional(),
  // Whether a run is waiting for a person, holds because it was paused, or waits for a used-up
  // quota; absent for one that never did any of these. A run without a terminal says what it waits
  // on, and a wait for a quota when it ends.
  attention: z
    .object({
      state: z.enum(['running', 'waiting', 'paused', 'quota']),
      reason: z.string().nullable().optional(),
      since: z.string(),
      kind: waitKindSchema.nullish(),
      until: z.string().optional(),
    })
    .optional(),
  // The run whose pipeline step started this one; absent, or null, for a run started on its own.
  parent: z.object({ execution: z.string(), step: z.string(), visit: z.number() }).nullish(),
  // The process id of the run's program; absent from records written before the field existed.
  pid: z.number().nullish(),
  state: z.looseObject({
    // What the run was started with; null, or absent, for no input.
    initial_input: z.unknown().optional(),
    steps_run: z.number().optional(),
    // How many times each edge has been taken, by the edge's index.
    fired: z.array(z.number()).optional(),
    failure: z
      .looseObject({ message: z.string().optional(), step: z.string().optional() })
      .nullable()
      .optional(),
  }),
})

const eventSchema = z.object({
  sequence: z.number(),
  kind: z.string(),
  step: z.string().nullable(),
  detail: z.unknown(),
})

// One event of a run's record.
export type RunEvent = z.infer<typeof eventSchema>

// `interrupted`: the record says running and nothing answers on the socket.
// `incomplete`: there is no readable summary.
export type ExecutionStatus = 'running' | 'completed' | 'failed' | 'interrupted' | 'incomplete'

// A run as the list of runs shows it.
export interface ExecutionSummary {
  id: string
  // The name a person gave the run, from the record's `name` file; null when it has none.
  name: string | null
  pipeline: string | null
  // The folder the run's steps work in; null when the record does not say.
  directory: string | null
  status: ExecutionStatus
  started: string | null
  ended: string | null
  currentStep: string | null
  stepsRun: number | null
  failure: string | null
  failureStep: string | null
  // How many times each edge has been taken, by the edge's index.
  fired: number[]
  // A run that is going on and can ask, that was paused or that met a used-up quota: whether it is
  // waiting for a person, and what for, holds, or waits for the quota. Null for any other run.
  attention: Attention | null
  // Whether the run was started with a terminal; null when the record does not say.
  interactive: boolean | null
  // The run, step and visit that started this run as a child run; null for a run started on its own.
  parent: ParentLink | null
}

// The run, step and visit that a child run was started from.
export interface ParentLink {
  execution: string
  step: string
  visit: number
}

// What a run that is not ended is doing.
export interface Attention {
  state: 'running' | 'waiting' | 'paused' | 'quota'
  reason: string | null
  since: string
  // What a run without a terminal waits on; null while it works, and for an interactive run.
  kind: WaitKind | null
  // When a wait for a quota ends; absent for every other state.
  until?: string
}

function incomplete(id: string): ExecutionSummary {
  return {
    id,
    name: null,
    pipeline: null,
    directory: null,
    status: 'incomplete',
    started: null,
    ended: null,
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

// The record a text holds; null when it is not the record of this run.
export function parseRecord(id: string, text: string): z.infer<typeof executionSchema> | null {
  let json: unknown
  try {
    json = JSON.parse(text)
  } catch {
    return null
  }
  const parsed = executionSchema.safeParse(json)
  return parsed.success && parsed.data.id === id ? parsed.data : null
}

// The summary a record's text holds, with the status the record claims; null
// when it is not one.
export function parseExecution(id: string, text: string): ExecutionSummary | null {
  const data = parseRecord(id, text)
  if (data === null) return null
  return {
    id,
    name: null,
    pipeline: data.pipeline,
    directory: data.directory ?? null,
    status: data.status,
    started: data.started,
    ended: data.ended,
    currentStep: data.current_step,
    stepsRun: data.state.steps_run ?? null,
    failure: data.state.failure?.message ?? null,
    failureStep: data.state.failure?.step ?? null,
    fired: data.state.fired ?? [],
    attention:
      data.attention === undefined
        ? null
        : {
            state: data.attention.state,
            reason: data.attention.reason ?? null,
            since: data.attention.since,
            kind: data.attention.kind ?? null,
            until: data.attention.until,
          },
    interactive: data.interactive ?? null,
    parent: data.parent ?? null,
  }
}

// What a run says it is waiting for, as long as it is going on: a run that has ended, or whose
// record says it is running and nothing answers, waits for nobody.
export function waitingFor(run: ExecutionSummary): string | null {
  return run.status === 'running' && run.attention?.state === 'waiting'
    ? (run.attention.reason ?? '')
    : null
}

// What a run without a terminal waits on, for the answer box, with its question as the text; at an
// edge marked Ask, the text is the step's result. Null for a run that does not wait, an
// interactive one (its terminal answers) and one whose record does not say what it waits on.
export function waitOf(run: ExecutionSummary): { kind: WaitKind; text: string } | null {
  const text = waitingFor(run)
  if (text === null || run.interactive !== false) return null
  const kind = run.attention?.kind ?? null
  return kind === null ? null : { kind, text }
}

// That a run waits for a used-up quota, and until when, with the date when that is not today. Null
// for a run that does not, or that is not going on.
export function quotaWaitText(run: ExecutionSummary, now: Date): string | null {
  if (run.status !== 'running' || run.attention?.state !== 'quota') return null
  const until = new Date(run.attention.until ?? '')
  if (Number.isNaN(until.getTime())) return 'Waiting for the quota'
  const today = until.toDateString() === now.toDateString()
  const time = today ? formatTimeOfDay(until) : formatStartTime(until.toISOString())
  return `Waiting for the quota until ${time}`
}

// `pause.json`, which `synapse-pipeline pause` and `resume` write: false once the run was resumed
// and has not read it yet.
const pauseSchema = z.object({ paused: z.boolean() })

// Where the pause of a run stands: asked for while its step still runs, or held before the next one.
export type PauseState = 'asked' | 'held'

// The pause of a run from its summary and the text of its `pause.json`, null when it has none. A
// run that is not going on, or was resumed, is not paused.
export function pauseOf(run: ExecutionSummary, text: string | null): PauseState | null {
  if (run.status !== 'running' || text === null) return null
  let json: unknown
  try {
    json = JSON.parse(text)
  } catch {
    return null
  }
  const parsed = pauseSchema.safeParse(json)
  if (!parsed.success || !parsed.data.paused) return null
  return run.attention?.state === 'paused' ? 'held' : 'asked'
}

// The events of `events.jsonl`. Each event is appended on its own, so a last
// line without its line feed may be half written and is left out, as is a
// line that is not an event.
export function parseEvents(text: string): RunEvent[] {
  const lines = text.split('\n')
  lines.pop()
  const events: RunEvent[] = []
  for (const line of lines) {
    if (line.trim() === '') continue
    try {
      const parsed = eventSchema.safeParse(JSON.parse(line))
      if (parsed.success) events.push(parsed.data)
    } catch {
      continue
    }
  }
  return events
}

// A run that is going answers on its socket; one whose record still says
// running and does not has died.
async function isListening(
  transport: Transport,
  id: string,
  records: string | undefined,
): Promise<boolean> {
  try {
    const answer = await transport.runRequest(id, { command: 'info' }, records)
    return answer.ok
  } catch {
    return false
  }
}

// `records` is a Home card's records folder when the run is the card's, where its socket is.
export async function summarize(
  transport: Transport,
  recordsDir: string,
  id: string,
  records?: string,
): Promise<ExecutionSummary> {
  const [text, name] = await Promise.all([
    transport.readText(`${recordsDir}/${id}/execution.json`).catch(() => null),
    readName(transport, recordsDir, id),
  ])
  const parsed = text === null ? null : parseExecution(id, text)
  const summary = parsed === null ? incomplete(id) : { ...parsed, name }
  if (summary.status !== 'running') return summary
  return {
    ...summary,
    status: (await isListening(transport, id, records)) ? 'running' : 'interrupted',
  }
}

// The run's name from its `name` file: a run with no file, or an empty one, has none.
async function readName(
  transport: Transport,
  recordsDir: string,
  id: string,
): Promise<string | null> {
  const text = await transport.readText(`${recordsDir}/${id}/name`).catch(() => null)
  const name = text?.trim() ?? ''
  return name === '' ? null : name
}

// The two lines a run is shown with in the sidebar. A named run shows its name, with the pipeline
// and start time under it; an unnamed one shows the pipeline and start time, and no second line
// of its own (its row keeps the id and step line).
export function runLabel(run: ExecutionSummary): { title: string; note: string | null } {
  const pipeline = run.pipeline ?? 'unknown pipeline'
  const started = run.started === null ? '' : formatStartTime(run.started)
  const where = started === '' ? pipeline : `${pipeline} · ${started}`
  return run.name === null ? { title: where, note: null } : { title: run.name, note: where }
}

// A run's row in the Executions sidebar: a title kept to one line, the name or else the pipeline,
// and the details under it, in this order: its wait for a quota, the pipeline when the title is a
// name, the start time, whether it runs in a terminal, the step it is on, and the run it is part of
// when it is a child run.
export function runRow(
  run: ExecutionSummary,
  now = new Date(),
): { title: string; details: string[] } {
  const pipeline = run.pipeline ?? 'unknown pipeline'
  const details = [
    quotaWaitText(run, now),
    run.name === null ? null : pipeline,
    run.started === null ? null : formatStartTime(run.started),
    run.interactive === null ? null : run.interactive ? 'interactive' : 'autonomous',
    run.currentStep,
    run.parent === null ? null : `part of ${run.parent.execution} · ${run.parent.step}`,
  ].filter((detail): detail is string => detail !== null)
  return { title: run.name ?? pipeline, details }
}

// Names a run, or clears its name when the trimmed name is empty. Throws with what the engine
// said when it refuses.
export async function setRunName(transport: Transport, id: string, name: string): Promise<void> {
  const trimmed = name.trim()
  const result = await transport.cli('synapse-pipeline', [
    'name',
    id,
    ...(trimmed === '' ? [] : [trimmed]),
  ])
  if (result.code !== 0) {
    throw new Error((result.stderr || result.stdout).trim() || `${id} could not be named`)
  }
}

// What `cleanup --format json` answers: the runs removed (or that would be, in a dry run), and
// the ones kept with the reason.
const cleanupSchema = z.object({
  format: z.literal('synapse-pipeline-cleanup/v1'),
  dry_run: z.boolean(),
  removed: z.array(z.string()),
  kept: z.array(z.object({ id: z.string(), reason: z.string() })),
})

// The runs a cleanup removed, and those it kept with why.
export interface CleanupResult {
  removed: string[]
  kept: { id: string; reason: string }[]
}

// What the app asks before it deletes one run, from its row or from its page.
export const DELETE_ONE_CONFIRM =
  'Delete the record of this run? Its transcripts, patches and outcomes are removed. The changes it made in the repository stay.'

const KEPT_REASONS: Record<string, string> = {
  running: 'running',
  not_found: 'not found',
  cannot_remove: 'cannot be removed',
}

// Why the engine kept a run it was asked to remove, in words. A reason this app does not know is
// shown as the engine wrote it.
export function keptReasonText(reason: string): string {
  return KEPT_REASONS[reason] ?? reason
}

// Which runs to clean up.
export type CleanupChoice = { kind: 'olderThan'; days: number } | { kind: 'all' }

// Both hosts take at most 32 arguments in a `cli` call: `cleanup`, `--format`, `json` and 29
// more, so the ids go 30 at a time to stay clear of it.
const CLEANUP_BATCH = 30

// The cleanup document in the answer. Cleanup exits 1 when it kept a run it was asked to remove,
// and still answers the document, so the code does not decide; an answer that is not the
// document is an error with what the engine said.
function readCleanup(result: CliResult): CleanupResult {
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error(result.stderr.trim() || 'cleanup did not answer JSON')
  }
  const parsed = cleanupSchema.safeParse(json)
  if (!parsed.success) {
    throw new Error(result.stderr.trim() || 'cleanup answered a format this app does not know')
  }
  return { removed: parsed.data.removed, kept: parsed.data.kept }
}

// Removes the records of the given runs. A running run, or one that is not there, is kept and
// reported in `kept`.
export async function removeExecutions(
  transport: Transport,
  ids: string[],
): Promise<CleanupResult> {
  const merged: CleanupResult = { removed: [], kept: [] }
  for (let at = 0; at < ids.length; at += CLEANUP_BATCH) {
    const batch = ids.slice(at, at + CLEANUP_BATCH)
    const result = readCleanup(
      await transport.cli('synapse-pipeline', ['cleanup', '--format', 'json', ...batch]),
    )
    merged.removed.push(...result.removed)
    merged.kept.push(...result.kept)
  }
  return merged
}

function cleanupArgs(choice: CleanupChoice): string[] {
  return choice.kind === 'all' ? ['--all'] : ['--older-than', `${choice.days}d`]
}

// What a cleanup would remove, without removing anything.
export async function planCleanup(
  transport: Transport,
  choice: CleanupChoice,
): Promise<CleanupResult> {
  return readCleanup(
    await transport.cli('synapse-pipeline', [
      'cleanup',
      ...cleanupArgs(choice),
      '--dry-run',
      '--format',
      'json',
    ]),
  )
}

// Removes the records of the finished runs the choice takes in.
export async function runCleanup(
  transport: Transport,
  choice: CleanupChoice,
): Promise<CleanupResult> {
  return readCleanup(
    await transport.cli('synapse-pipeline', [
      'cleanup',
      ...cleanupArgs(choice),
      '--format',
      'json',
    ]),
  )
}

// The folder holding the records of runs: a Home card's own when `records` is its records folder,
// else the work directory's; null when there is no work directory.
export async function runsFolder(transport: Transport, records?: string): Promise<string | null> {
  if (records !== undefined) return `${records}/pipelines`
  return (await transport.getPaths()).recordsDir
}

// One run's name, from its record, or null when it has none or there is no work directory.
export async function readRunName(
  transport: Transport,
  id: string,
  records?: string,
): Promise<string | null> {
  const recordsDir = await runsFolder(transport, records)
  return recordsDir === null ? null : readName(transport, recordsDir, id)
}

// The patch a run saved, when it ended, of what it changed in its folder; null while it has none: it
// goes on, it was killed, or its folder was in no repository.
export async function readRunPatch(
  transport: Transport,
  id: string,
  records?: string,
): Promise<string | null> {
  const recordsDir = await runsFolder(transport, records)
  if (recordsDir === null) return null
  const patches = `${recordsDir}/${id}/patches`
  // A record with no patch yet has no folder of them.
  const entries = await transport.readDir(patches).catch(() => [])
  if (!entries.some((entry) => entry.name === 'run.patch')) return null
  return transport.readText(`${patches}/run.patch`)
}

// One run's summary, from its record, with the status it really has.
export async function readSummary(
  transport: Transport,
  id: string,
  records?: string,
): Promise<ExecutionSummary> {
  const recordsDir = await runsFolder(transport, records)
  if (recordsDir === null) return incomplete(id)
  return summarize(transport, recordsDir, id, records)
}

// Every run, newest first; one with no readable summary goes last.
export async function listExecutions(transport: Transport): Promise<ExecutionSummary[]> {
  const { recordsDir } = await transport.getPaths()
  if (recordsDir === null) return []
  return listIn(transport, recordsDir)
}

// The runs recorded in a Home card's records folder, newest first. A folder with no run yet is
// empty.
export async function listCardExecutions(
  transport: Transport,
  records: string,
): Promise<ExecutionSummary[]> {
  return listIn(transport, `${records}/pipelines`, records).catch(() => [])
}

async function listIn(
  transport: Transport,
  recordsDir: string,
  records?: string,
): Promise<ExecutionSummary[]> {
  const entries = await transport.readDir(recordsDir)
  const summaries = await Promise.all(
    entries.filter((e) => e.isDir).map((e) => summarize(transport, recordsDir, e.name, records)),
  )
  return summaries.sort((a, b) => (b.started ?? '').localeCompare(a.started ?? ''))
}

// A run's summary with its events and its pause.
export interface ExecutionRecord {
  summary: ExecutionSummary
  events: RunEvent[]
  pause: PauseState | null
}

// One run's summary, its events and its pause, from its record. `records` is a Home card's records folder
// when the run is the card's; the record is then read from it and not from the default folder.
export async function readExecution(
  transport: Transport,
  id: string,
  records?: string,
): Promise<ExecutionRecord> {
  const recordsDir = await runsFolder(transport, records)
  if (recordsDir === null) throw new Error('there is no work directory')
  const [summary, events, pause] = await Promise.all([
    summarize(transport, recordsDir, id, records),
    transport
      .readText(`${recordsDir}/${id}/events.jsonl`)
      .then(parseEvents)
      .catch(() => []),
    transport.readText(`${recordsDir}/${id}/pause.json`).catch(() => null),
  ])
  return { summary, events, pause: pauseOf(summary, pause) }
}
