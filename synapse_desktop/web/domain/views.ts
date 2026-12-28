// Views and reports of the vault: saved questions about the notes, as `synapse vault-search` and
// `synapse vault-check` give them. The app never parses a `.synapse` text itself; it asks the CLI,
// with `--source -` for a draft that is not saved yet.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'
import type { Problem } from './pipelines.ts'

// A view or a report.
export type ViewKind = 'view' | 'report'

const rowSchema = z.object({
  path: z.string(),
  // Keyed by field path; a value keeps its JSON type.
  fields: z.record(z.string(), z.unknown()),
})

const sectionSchema = z.object({
  id: z.string(),
  title: z.string(),
  rows: z.array(rowSchema),
})

const searchSchema = z.object({
  format: z.literal('synapse-vault-search/v1'),
  sections: z.array(sectionSchema),
})

const definitionSchema = z.object({
  id: z.string(),
  description: z.string(),
  shipped: z.boolean(),
  file: z.string(),
})

const viewDefinitionSchema = definitionSchema.extend({
  // The view's Fields, in their order.
  fields: z.array(z.string()),
})

const reportDefinitionSchema = definitionSchema.extend({
  sections: z.array(
    z.object({
      id: z.string(),
      title: z.string(),
      // The view the section names; null when it writes its own rule.
      view: z.string().nullable(),
    }),
  ),
})

const viewsSchema = z.object({
  format: z.literal('synapse-vault-search-definitions/v1'),
  views: z.array(viewDefinitionSchema),
})

const reportsSchema = z.object({
  format: z.literal('synapse-vault-search-definitions/v1'),
  reports: z.array(reportDefinitionSchema),
})

const checkSchema = z.object({
  format: z.literal('synapse-vault-check/v1'),
  notes: z.object({
    checked: z.number(),
    conformant: z.number(),
    violations: z.number(),
    legacy: z.number(),
  }),
  violations: z.array(z.object({ name: z.string(), message: z.string() })),
  definitions: z.array(
    z.object({ file: z.string(), id: z.string(), kind: z.enum(['view', 'report']) }),
  ),
  problems: z.array(
    z.object({ file: z.string(), line: z.number(), column: z.number(), message: z.string() }),
  ),
  lint: z.array(z.object({ name: z.string(), message: z.string() })),
})

// A note that a view or report lists.
export type SearchRow = z.infer<typeof rowSchema>
// The rows under one title.
export type SearchSection = z.infer<typeof sectionSchema>
// A view as the vault or the package defines it.
export type ViewDefinition = z.infer<typeof viewDefinitionSchema>
// A report as the vault or the package defines it.
export type ReportDefinition = z.infer<typeof reportDefinitionSchema>

const kindFlag = (kind: ViewKind): string => (kind === 'view' ? '--view' : '--report')

function failure(args: readonly string[], stderr: string): Error {
  return new Error(stderr.trim() === '' ? `${args.join(' ')} failed` : stderr.trim())
}

// Why something of the vault could not be read, in the words the app shows.
export function vaultErrorText(error: string): string {
  return error.includes('no vault') ? 'No vault is chosen.' : error
}

// The answer of a call as the schema reads it. Throws with the CLI's own words when the call
// failed, and when it answers in a format this app does not know.
async function ask<T>(
  transport: Transport,
  args: string[],
  schema: z.ZodType<T>,
  stdin?: string,
): Promise<T> {
  const result = await transport.cli('synapse', args, stdin === undefined ? undefined : { stdin })
  if (result.code !== 0) throw failure(args, result.stderr)
  return readJson(args, result.stdout, schema)
}

function readJson<T>(args: readonly string[], stdout: string, schema: z.ZodType<T>): T {
  let json: unknown
  try {
    json = JSON.parse(stdout)
  } catch {
    throw new Error(`${args[0]} did not answer JSON`)
  }
  const parsed = schema.safeParse(json)
  if (!parsed.success) throw new Error(`${args[0]} answered a form this app does not know`)
  return parsed.data
}

// Every view: the vault's, and the shipped ones the vault does not replace.
export async function listViews(transport: Transport): Promise<ViewDefinition[]> {
  const args = ['vault-search', '--views', '--format', 'json']
  return (await ask(transport, args, viewsSchema)).views
}

// Every report: the vault's, and the shipped ones the vault does not replace.
export async function listReports(transport: Transport): Promise<ReportDefinition[]> {
  const args = ['vault-search', '--reports', '--format', 'json']
  return (await ask(transport, args, reportsSchema)).reports
}

// The rows of a view, as its one section.
export async function runView(transport: Transport, id: string): Promise<SearchSection[]> {
  const args = ['vault-search', '--view', id, '--format', 'json']
  return (await ask(transport, args, searchSchema)).sections
}

// The rows of each section of a report, in its order.
export async function runReport(transport: Transport, id: string): Promise<SearchSection[]> {
  const args = ['vault-search', '--report', id, '--format', 'json']
  return (await ask(transport, args, searchSchema)).sections
}

// The rows of every note the rule matches, with the fields as typed values, the rows of all
// sections in one list.
export async function searchRule(
  transport: Transport,
  rule: unknown,
  fields: readonly string[],
): Promise<SearchRow[]> {
  const args = ['vault-search', '--fields', fields.join(','), '--format', 'json']
  const { sections } = await ask(transport, args, searchSchema, JSON.stringify(rule))
  return sections.flatMap((section) => section.rows)
}

function problemOf(file: string, line: number, column: number, message: string): Problem {
  return { severity: 'error', file: file === '' ? null : file, line, column, message }
}

// What checking the text of a definition answers.
export interface DraftCheck {
  problems: Problem[]
  // What the text declares, as the program read it.
  definitions: { id: string; kind: ViewKind }[]
}

// What is wrong with a view or a report that is not saved yet, and what it declares. Throws when
// the check cannot run.
export async function checkDraft(transport: Transport, text: string): Promise<DraftCheck> {
  const args = ['vault-check', '--source', '-', '--format', 'json']
  const result = await transport.cli('synapse', args, { stdin: text })
  // Exit 1 with a report on standard output is a draft with problems, not a failed call.
  if (result.code !== 0 && (result.code !== 1 || result.stdout.trim() === '')) {
    throw failure(args, result.stderr)
  }
  const check = readJson(args, result.stdout, checkSchema)
  return {
    problems: check.problems.map((p) => problemOf(p.file, p.line, p.column, p.message)),
    definitions: check.definitions.map(({ id, kind }) => ({ id, kind })),
  }
}

// What is wrong with a view or a report that is not saved yet; none when it is fine. Throws when
// the check cannot run.
export async function checkSource(transport: Transport, text: string): Promise<Problem[]> {
  return (await checkDraft(transport, text)).problems
}

// The problems `vault-search` prints when a definition cannot be used, one per line:
// `[file:]line:column: message`. A line of another shape is kept whole as a message.
function searchProblems(text: string): Problem[] {
  const problems: Problem[] = []
  for (const raw of text.split('\n')) {
    const line = raw.trim()
    if (line === '') continue
    const located = /^(?:(.*):)?(\d+):(\d+): (.*)$/.exec(line)
    problems.push(
      located
        ? problemOf(located[1] ?? '', Number(located[2]), Number(located[3]), located[4] ?? '')
        : { severity: 'error', file: null, line: null, column: null, message: line },
    )
  }
  return problems
}

// What a draft would list.
export interface SourcePreview {
  // The rows the draft gives; empty when it cannot be used.
  sections: SearchSection[]
  // Why the draft cannot be used.
  problems: Problem[]
}

// The rows a view or report that is not saved yet would give, as if it were the one with that id.
export async function previewSource(
  transport: Transport,
  kind: ViewKind,
  id: string,
  text: string,
): Promise<SourcePreview> {
  const args = ['vault-search', kindFlag(kind), id, '--source', '-', '--format', 'json']
  const result = await transport.cli('synapse', args, { stdin: text })
  if (result.code !== 0) {
    const problems = searchProblems(result.stderr)
    if (problems.length === 0) throw failure(args, result.stderr)
    return { sections: [], problems }
  }
  return { sections: readJson(args, result.stdout, searchSchema).sections, problems: [] }
}

// The reports with a section that names the view.
export function reportsUsing(
  reports: readonly ReportDefinition[],
  viewId: string,
): ReportDefinition[] {
  return reports.filter((report) => report.sections.some((section) => section.view === viewId))
}

// Why the vault cannot take a view or report with the id; null when it can. The views and reports
// of a vault share their ids: two files with the same id are both left out, even a view and a
// report. A shipped definition is not in the way: one in the vault takes its place.
export function idTakenInVault(
  kind: ViewKind,
  id: string,
  views: readonly ViewDefinition[],
  reports: readonly ReportDefinition[],
): string | null {
  const own = (definitions: readonly { id: string; shipped: boolean }[]) =>
    definitions.some((d) => d.id === id && !d.shipped)
  const [same, other] = kind === 'view' ? [views, reports] : [reports, views]
  const otherKind: ViewKind = kind === 'view' ? 'report' : 'view'
  if (own(same)) return `A ${kind} named ${id} is already in the vault.`
  if (own(other)) {
    return `A ${otherKind} named ${id} is already in the vault. The views and reports of a vault share their names.`
  }
  return null
}

// Where a new view or report starts. Both are valid as they are.
export function templateFor(kind: ViewKind, id: string): string {
  switch (kind) {
    case 'view':
      return [
        '-- Say what this view shows.',
        `View ${id} [`,
        '   Description => "Say what this view shows.",',
        '   Where       => [[:note, "status", "TODO"]],',
        '   Fields      => ["frontmatter.title"]',
        '];',
        '',
      ].join('\n')
    case 'report':
      return [
        '-- Say what this report shows.',
        `Report ${id} [Description => "Say what this report shows."] {`,
        '   Recent [View => Recently_Updated, Title => "Updated last"];',
        '}',
        '',
      ].join('\n')
  }
}
