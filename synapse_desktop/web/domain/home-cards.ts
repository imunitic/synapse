// What a Home card decides: for a pipeline card, which runs are its own, whether its result is
// stale and which cards the timer refreshes; for a view or report card, the rows of the vault as a
// result; and for all of them, how the result is laid out in the card's view. The components only show what these
// functions return.

import { z } from 'zod'
import type {
  Harness,
  HomeCard,
  HomeView,
  PipelineHomeCard,
  ReportHomeCard,
  Transport,
  ViewHomeCard,
} from '../../shared/transport.ts'
import { readRecordedSession, type Activity } from './activity.ts'
import {
  listCardExecutions,
  parseEvents,
  type ExecutionSummary,
  type RunEvent,
} from './executions.ts'
import { liveSession } from './live.ts'
import { latestAction } from './note-run.ts'
import type { InputField, PipelineDescription } from './pipelines.ts'
import type { RunInput } from './run-input.ts'
import {
  listReports,
  listViews,
  runReport,
  runView,
  type ReportDefinition,
  type SearchSection,
  type ViewDefinition,
} from './views.ts'

// Whether a card shows a view of the vault rather than a pipeline's result.
export function isViewCard(card: HomeCard): card is ViewHomeCard {
  return 'vaultView' in card
}

// Whether a card shows a report of the vault.
export function isReportCard(card: HomeCard): card is ReportHomeCard {
  return 'vaultReport' in card
}

// Whether a card shows a pipeline's result, the only kind of card that has runs.
export function isPipelineCard(card: HomeCard): card is PipelineHomeCard {
  return 'pipeline' in card
}

// The name of what a card shows: its pipeline, view or report.
// What a card shows, in a word: pipeline, view or report.
export function cardKind(card: HomeCard): 'pipeline' | 'view' | 'report' {
  if (isViewCard(card)) return 'view'
  if (isReportCard(card)) return 'report'
  return 'pipeline'
}

// The view, report or pipeline that a card shows.
export function cardSource(card: HomeCard): string {
  if (isViewCard(card)) return card.vaultView
  if (isReportCard(card)) return card.vaultReport
  return card.pipeline
}

// The name every run of a card is started with, so its runs can be told from other runs of the
// same pipeline.
export function cardRunName(card: PipelineHomeCard): string {
  return `Home: ${card.title}`
}

// The card's own runs among all runs: same pipeline and the card's run name, newest first.
export function cardRuns(
  runs: readonly ExecutionSummary[],
  card: PipelineHomeCard,
): ExecutionSummary[] {
  const name = cardRunName(card)
  return runs
    .filter((run) => run.pipeline === card.pipeline && run.name === name)
    .sort((a, b) => startedAt(b) - startedAt(a))
}

// When a run began, in milliseconds; a run without a readable start sorts as the oldest.
function startedAt(run: ExecutionSummary): number {
  const time = run.started === null ? Number.NaN : Date.parse(run.started)
  return Number.isNaN(time) ? Number.NEGATIVE_INFINITY : time
}

// The runs of a card that its face tells of.
export interface CardRuns {
  running: ExecutionSummary | null
  lastCompleted: ExecutionSummary | null
  // The newest run that failed or was interrupted after the last completed one.
  failedSince: ExecutionSummary | null
}

// Picks those runs out of all runs, which come newest first.
export function cardState(runs: readonly ExecutionSummary[], card: PipelineHomeCard): CardRuns {
  const own = cardRuns(runs, card)
  const running = own.find((run) => run.status === 'running') ?? null
  const completedAt = own.findIndex((run) => run.status === 'completed')
  const lastCompleted = completedAt === -1 ? null : (own[completedAt] ?? null)
  // `own` is newest first, so the runs before the last completed one began after it.
  const newer = completedAt === -1 ? own : own.slice(0, completedAt)
  const failedSince =
    newer.find((run) => run.status === 'failed' || run.status === 'interrupted') ?? null
  return { running, lastCompleted, failedSince }
}

// Starts the card's run in its own folder, recording into its own records folder; answers the new
// run's id.
export async function startCardRun(transport: Transport, card: PipelineHomeCard): Promise<string> {
  const { path, records } = await transport.homeCardFolder(card.id)
  const { executionId } = await transport.startRun(
    card.pipeline,
    card.input,
    path,
    cardRunName(card),
    undefined,
    records,
  )
  return executionId
}

// What a running card shows: the one line of what its run is doing, and the harness of the session
// that does it, when a session is open and its transcript says which.
export interface CardWork {
  line: string | null
  harness: Harness | null
}

// The step a running card's run is on, and the transcript of the session open in it. A visit whose
// session has finished has no transcript; the step is the newest one started.
export function cardStep(
  events: readonly RunEvent[],
  run: Pick<ExecutionSummary, 'status' | 'currentStep'>,
): { step: string | null; transcript: string | null } {
  const live = liveSession(events, run)
  if (live !== null) return { step: live.step, transcript: live.transcript }
  const started = events.findLast((event) => event.kind === 'step.started')
  return { step: started?.step ?? run.currentStep, transcript: null }
}

// The line of a running card: the newest action of the open session, or the step's name while
// the session has none.
export function cardWork(step: string | null, activity: Activity | null): CardWork {
  const action = activity === null ? null : latestAction(activity)
  const harness = activity === null || activity.harness === 'unknown' ? null : activity.harness
  return { line: action ?? step, harness }
}

// A card's runs and the result of its last completed run, read from the card's own records
// folder, and what its running run is doing. A card with no folder yet, or no run, has none.
export async function readCardRuns(
  transport: Transport,
  card: PipelineHomeCard,
): Promise<{ runs: CardRuns; result: CardResult | null; work: CardWork | null }> {
  const { records } = await transport.homeCardFolder(card.id)
  const runs = cardState(await listCardExecutions(transport, records), card)
  const work = runs.running === null ? null : await readCardWork(transport, records, runs.running)
  const completed = runs.lastCompleted
  const result =
    completed === null
      ? null
      : await transport
          .readText(`${records}/pipelines/${completed.id}/execution.json`)
          .then(readFinalResult)
          .catch(() => null)
  return { runs, result, work }
}

// What a running run of a card is doing, from its record's events and the open session's
// transcript. A record or transcript that cannot be read yet leaves the line to the step's name.
async function readCardWork(
  transport: Transport,
  records: string,
  run: ExecutionSummary,
): Promise<CardWork> {
  const events = await transport
    .readText(`${records}/pipelines/${run.id}/events.jsonl`)
    .then(parseEvents)
    .catch(() => [])
  const { step, transcript } = cardStep(events, run)
  const activity =
    transcript === null
      ? null
      : await transport
          .readText(transcript)
          .then(readRecordedSession)
          .catch(() => null)
  return cardWork(step, activity)
}

// The final result of a completed run.
export interface CardResult {
  summary: string
  data: Record<string, unknown>
}

const recordSchema = z.looseObject({
  state: z.looseObject({
    previous_output: z
      .looseObject({
        summary: z.string(),
        data: z.record(z.string(), z.unknown()).nullish(),
      })
      .nullish(),
  }),
})

// The final result in a run's record `<records>/<id>/execution.json`: the state's
// `previous_output`, or null when the record does not hold one. Give it only a completed run's
// record: in a failed run, `previous_output` is the last step that succeeded, not a final result.
export function readFinalResult(recordText: string): CardResult | null {
  let json: unknown
  try {
    json = JSON.parse(recordText)
  } catch {
    return null
  }
  const parsed = recordSchema.safeParse(json)
  const output = parsed.success ? parsed.data.state.previous_output : null
  if (output === null || output === undefined) return null
  return { summary: output.summary, data: output.data ?? {} }
}

// Whether a result that ended at `endedIso` is due for a refresh: it is as old as the interval,
// or older. A time that cannot be read counts as stale.
export function isStale(endedIso: string, refreshHours: number, now: Date): boolean {
  const ended = Date.parse(endedIso)
  if (Number.isNaN(ended)) return true
  return now.getTime() - ended >= refreshHours * 3_600_000
}

// The cards the timer starts a run for: every pipeline card without a running run. `running`
// holds the ids of the cards whose run is going. A view or report card has no run.
export function cardsToRefresh(
  cards: readonly HomeCard[],
  running: ReadonlySet<string>,
): PipelineHomeCard[] {
  return cards.filter(
    (card): card is PipelineHomeCard => isPipelineCard(card) && !running.has(card.id),
  )
}

// The field of a view card's result that holds its rows, and the one that counts them.
export const viewRowsField = 'rows'
export const viewCountField = 'count'
// The field of a row that holds the note's path, which a click on the row opens.
export const viewPathField = 'path'

// A view's rows as the result a card lays out, so a view card takes the layouts of a pipeline
// card: `rows` holds each row's fields with its `path`, `count` the number of rows, and the
// summary says how many notes there are. A view gives one section; any others are taken too.
export function viewCardResult(sections: readonly SearchSection[]): CardResult {
  const rows = sections.flatMap((section) =>
    section.rows.map((row) => ({ ...row.fields, [viewPathField]: row.path })),
  )
  return rowsResult(rows)
}

// Rows of the vault as a card's result: the rows, their count, and a summary of how many notes.
function rowsResult(rows: Record<string, unknown>[]): CardResult {
  const count = rows.length
  return {
    summary: count === 1 ? '1 note' : `${count} notes`,
    data: { [viewRowsField]: rows, [viewCountField]: count },
  }
}

// The fields a view card's form offers: one list, its rows, whose items have the path and the
// view's Fields, and the count of rows.
export function viewCardFields(fields: readonly string[]): ViewFields {
  return {
    lists: [{ name: viewRowsField, itemFields: [...new Set([viewPathField, ...fields])] }],
    integers: [viewCountField],
    strings: [],
  }
}

// What a view card shows, read again each time Home shows it: the view's rows as a result, or
// `missing` when no view has the card's id, or the error when the view cannot be read.
export async function readViewCard(
  transport: Transport,
  card: ViewHomeCard,
): Promise<
  | { status: 'ready'; result: CardResult }
  | { status: 'missing' }
  | { status: 'failed'; error: string }
> {
  try {
    return { status: 'ready', result: viewCardResult(await runView(transport, card.vaultView)) }
  } catch (error) {
    const views = await listViews(transport).catch(() => null)
    if (views !== null && !views.some((view) => view.id === card.vaultView)) {
      return { status: 'missing' }
    }
    return { status: 'failed', error: error instanceof Error ? error.message : String(error) }
  }
}

// The field of a report card's row that holds the title of its section, by which its rows are
// grouped.
export const reportSectionField = 'section'

// A report's rows as the result a card lays out: the rows of every section, in order, each with its
// section's title in `section`, so a list grouped by it shows one heading per section. A section
// without rows gives no row and so no heading.
export function reportCardResult(sections: readonly SearchSection[]): CardResult {
  const rows = sections.flatMap((section) =>
    section.rows.map((row) => ({
      ...row.fields,
      [viewPathField]: row.path,
      [reportSectionField]: section.title,
    })),
  )
  return rowsResult(rows)
}

// The fields a report card's form offers: those of a view card, from the Fields of every view the
// report's sections name, each once. A section that writes its own rule offers none.
export function reportCardFields(
  report: ReportDefinition,
  views: readonly ViewDefinition[],
): ViewFields {
  const fields = new Set<string>()
  for (const section of report.sections) {
    const named = views.find((view) => view.id === section.view)
    for (const field of named?.fields ?? []) fields.add(field)
  }
  return viewCardFields([...fields])
}

// What a report card shows, read again each time Home shows it: the report's rows as a result, or
// `missing` when no report has the card's id, or the error when the report cannot be read.
export async function readReportCard(
  transport: Transport,
  card: ReportHomeCard,
): Promise<
  | { status: 'ready'; result: CardResult }
  | { status: 'missing' }
  | { status: 'failed'; error: string }
> {
  try {
    return {
      status: 'ready',
      result: reportCardResult(await runReport(transport, card.vaultReport)),
    }
  } catch (error) {
    const reports = await listReports(transport).catch(() => null)
    if (reports !== null && !reports.some((report) => report.id === card.vaultReport)) {
      return { status: 'missing' }
    }
    return { status: 'failed', error: error instanceof Error ? error.message : String(error) }
  }
}

// The colour a pipeline may give a badge or a tile. `neutral`, or any other word, gives none.
export type Tone = 'good' | 'bad' | 'warn'

// A row of a card that lays out a list.
export interface ListRow {
  title: string
  subtitle?: string
  link?: string
  badge?: string
  tone?: Tone
  link2?: string
  link2Label?: string
  // Longer text shown folded under the row, opened by its label.
  details?: string
  detailsLabel?: string
  // The vault note a click on the row opens: the path of a view card's row.
  note?: string
}

// A number of a card that lays out tiles.
export interface LaidOutTile {
  label: string
  value: number
  tone?: Tone
}

// What a card shows, by its layout.
export type LaidOut =
  | { layout: 'list'; groups: { heading: string | null; rows: ListRow[] }[] }
  | { layout: 'tiles'; tiles: LaidOutTile[] }
  | { layout: 'text'; markdown: string }

// How many rows a laid-out list has, null for a result that is no list.
export function rowCount(laidOut: LaidOut): number | null {
  if (laidOut.layout !== 'list') return null
  return laidOut.groups.reduce((count, { rows }) => count + rows.length, 0)
}

// A field of the result that does not hold what a setting of the card needs, named by the label
// the card's form gives the setting.
export interface Misfit {
  field: string
  setting: string
  need: 'text' | 'whole number' | 'list of rows' | 'web address'
}

// `the field path in Link of a row holds no web address`.
export function misfitText(misfit: Misfit): string {
  return `the field ${misfit.field} in ${misfit.setting} holds no ${misfit.need}`
}

// A card's misfits as one sentence, each told once.
export function misfitsText(misfits: readonly Misfit[]): string {
  return `Some rows do not fit: ${[...new Set(misfits.map(misfitText))].join('; ')}.`
}

// The result shown in the card's view. It never fails: a field the view names that the data
// lacks, or that holds a value of another type, is named in `misfits` and the rest is shown. An
// item without a subtitle, link, badge, tone, second link, details or group is shown without it;
// only a value of the wrong type there is a misfit. A tone that is not `good`, `bad` or `warn` gives
// no colour. Details that are empty or only spaces are shown as none. With `noteField`, each row
// that has a text there opens that note.
export function layOut(
  view: HomeView,
  result: CardResult,
  noteField?: string,
): { laidOut: LaidOut; misfits: Misfit[] } {
  const misfits = new Misfits()
  switch (view.layout) {
    case 'text':
      return { laidOut: { layout: 'text', markdown: result.summary }, misfits: [] }
    case 'tiles': {
      const tiles: LaidOutTile[] = []
      for (const tile of view.tiles) {
        const value = result.data[tile.field]
        if (typeof value !== 'number' || !Number.isInteger(value)) {
          misfits.add(tile.field, `the tile ${tile.label}`, 'whole number')
          continue
        }
        const shown: LaidOutTile = { label: tile.label, value }
        if (tile.tone !== undefined) {
          const word = result.data[tile.tone]
          if (typeof word === 'string') {
            const tone = toneOf(word)
            if (tone !== null) shown.tone = tone
          } else if (word !== undefined && word !== null) {
            misfits.add(tile.tone, `the colour of ${tile.label}`, 'text')
          }
        }
        tiles.push(shown)
      }
      return { laidOut: { layout: 'tiles', tiles }, misfits: misfits.all() }
    }
    case 'list': {
      const items = result.data[view.items]
      const groups: { heading: string | null; rows: ListRow[] }[] = []
      if (!Array.isArray(items)) {
        misfits.add(view.items, 'The list', 'list of rows')
        return { laidOut: { layout: 'list', groups }, misfits: misfits.all() }
      }
      const byHeading = new Map<string | null, ListRow[]>()
      for (const item of items) {
        if (typeof item !== 'object' || item === null || Array.isArray(item)) {
          misfits.add(view.items, 'The list', 'list of rows')
          continue
        }
        const fields = item as Record<string, unknown>
        const title = text(fields[view.title])
        if (title === null) {
          misfits.add(view.title, 'Title of a row', 'text')
          continue
        }
        const row: ListRow = { title }
        const note = noteField === undefined ? null : text(fields[noteField])
        if (note !== null) row.note = note
        const subtitle = optionalText(fields, view.subtitle, 'Line under the title', misfits)
        if (subtitle !== null) row.subtitle = subtitle
        const badge = optionalText(fields, view.badge, 'Badge', misfits)
        if (badge !== null) row.badge = badge
        const tone = optionalText(fields, view.tone, 'Badge colour from', misfits)
        if (tone !== null) {
          const known = toneOf(tone)
          if (known !== null) row.tone = known
        }
        const link = optionalText(fields, view.link, 'Link of a row', misfits)
        if (link !== null && view.link !== undefined) {
          if (isWebLink(link)) row.link = link
          else misfits.add(view.link, 'Link of a row', 'web address')
        }
        const link2 = optionalText(fields, view.link2, 'Second link', misfits)
        if (link2 !== null && view.link2 !== undefined) {
          if (isWebLink(link2)) {
            row.link2 = link2
            if (view.link2Label !== undefined) row.link2Label = view.link2Label
          } else {
            misfits.add(view.link2, 'Second link', 'web address')
          }
        }
        const details = optionalText(fields, view.details, 'Details, folded', misfits)
        if (details !== null && details.trim() !== '' && view.detailsLabel !== undefined) {
          row.details = details
          row.detailsLabel = view.detailsLabel
        }
        const heading = optionalText(fields, view.group, 'Group rows by', misfits)
        let rows = byHeading.get(heading)
        if (rows === undefined) {
          rows = []
          byHeading.set(heading, rows)
          groups.push({ heading, rows })
        }
        rows.push(row)
      }
      return { laidOut: { layout: 'list', groups }, misfits: misfits.all() }
    }
  }
}

// A value shown as text: a string, or a number written out; null for any other value.
function text(value: unknown): string | null {
  if (typeof value === 'string') return value
  if (typeof value === 'number' && Number.isFinite(value)) return String(value)
  return null
}

// The text of an item's optional field: null when the view names no field or the item has no
// value there, and null with the field named as a misfit when the value is not text.
function optionalText(
  fields: Record<string, unknown>,
  name: string | undefined,
  setting: string,
  misfits: Misfits,
): string | null {
  if (name === undefined) return null
  const value = fields[name]
  if (value === undefined || value === null) return null
  const shown = text(value)
  if (shown === null) misfits.add(name, setting, 'text')
  return shown
}

// The misfits of one result, each field and setting once.
class Misfits {
  private readonly found = new Map<string, Misfit>()

  add(field: string, setting: string, need: Misfit['need']): void {
    this.found.set(`${field}\u0000${setting}`, { field, setting, need })
  }

  all(): Misfit[] {
    return [...this.found.values()]
  }
}

// The colour a tone word gives, or null for `neutral` and any other word.
function toneOf(word: string): Tone | null {
  return word === 'good' || word === 'bad' || word === 'warn' ? word : null
}

// Whether a link may be opened from a card: an http or https address.
function isWebLink(link: string): boolean {
  try {
    const protocol = new URL(link).protocol
    return protocol === 'http:' || protocol === 'https:'
  } catch {
    return false
  }
}

// The fields a view may name, from the pipeline's declared Data (`show --format json`).
export interface ViewFields {
  lists: { name: string; itemFields: string[] }[]
  integers: string[]
  strings: string[]
}

// The fields of the final result, as the steps that may end the run declare them: a step's own
// `Data` and the data of each of its outcomes. The steps that may end it are the last one, which
// goes on to the end with no edge written, and every step with an edge to End. Only `list` fields
// whose items have fields, `integer` fields and `string` fields are offered; a name declared by
// more than one step is offered once.
export function viewFields(description: PipelineDescription): ViewFields {
  const finalSteps = new Set(
    description.edges.filter((edge) => edge.to === 'End').map((edge) => edge.from),
  )
  const last = description.steps.at(-1)
  if (last !== undefined) finalSteps.add(last.name)
  const lists = new Map<string, string[]>()
  const integers = new Set<string>()
  const strings = new Set<string>()
  const take = (fields: readonly InputField[]): void => {
    for (const field of fields) {
      if (field.type === 'integer') integers.add(field.name)
      else if (field.type === 'string') strings.add(field.name)
      else if (field.type === 'list' && typeof field.items === 'object' && !lists.has(field.name)) {
        lists.set(
          field.name,
          field.items.fields.map((item) => item.name),
        )
      }
    }
  }
  for (const step of description.steps) {
    if (!finalSteps.has(step.name)) continue
    if (step.data !== null) take(step.data.fields)
    for (const outcome of step.outcomes ?? []) {
      if (outcome.data !== null) take(outcome.data)
    }
  }
  return {
    lists: [...lists].map(([name, itemFields]) => ({ name, itemFields })),
    integers: [...integers],
    strings: [...strings],
  }
}

// The input a card is saved with, or why it cannot be saved yet. Once the pipeline is read, the
// input is what the editor holds, or none when the pipeline declares no input. While the pipeline
// is not read (still loading, or it failed), a changed card of the same pipeline keeps its input,
// so changing only the title does not drop it. A new pipeline still loading cannot be saved yet;
// one that cannot be read gets no input.
export function cardInputToSave(choice: {
  card: HomeCard | null
  pipeline: string
  read: 'loading' | 'failed' | 'ready'
  declaresInput: boolean
  typed: RunInput
}): { ok: true; input: unknown } | { ok: false; error: string } {
  const { card, pipeline, read, declaresInput, typed } = choice
  if (read === 'ready') {
    if (!declaresInput) return { ok: true, input: null }
    if (!typed.ok) return typed
    return { ok: true, input: typed.value ?? null }
  }
  if (card !== null && isPipelineCard(card) && card.pipeline === pipeline) {
    return { ok: true, input: card.input }
  }
  if (read === 'loading') return { ok: false, error: 'Wait until the pipeline is read.' }
  return { ok: true, input: null }
}
