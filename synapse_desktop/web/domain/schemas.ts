// Note schemas: the shipped ones and the vault's own in `.synapse/schema/`, as `synapse schema`
// gives them. The app never parses a `.synapse` text itself; it asks `synapse schema check -`.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'
import type { Problem } from './pipelines.ts'

const sourceSchema = z.enum(['vault', 'package'])

// Where a note's status is: a field or a section of the schema.
const statusSchema = z
  .union([z.object({ field: z.string() }), z.object({ section: z.string() })])
  .nullable()

const listedSchema = z.object({
  id: z.string(),
  source: sourceSchema,
  path: z.string(),
  // The notes whose `schema:` declares it.
  notes: z.number(),
  // A vault file with the id of a shipped schema, which no note can use.
  reserved: z.boolean(),
  // A shipped schema the vault changes with an override file.
  overridden: z.boolean(),
  id_field: z.string().nullable(),
  status: statusSchema,
  // Why the schema cannot be used; null when it can.
  problem: z.string().nullable(),
})

const listSchema = z.object({ schemas: z.array(listedSchema) })

const summarySchema = z.object({
  id: z.string().nullable(),
  fields: z.array(
    z.object({
      name: z.string(),
      type: z.string(),
      required: z.boolean(),
      // Each rule in words.
      rules: z.array(z.string()),
      description: z.string().nullable(),
    }),
  ),
  sections: z.array(
    z.object({
      title: z.string().nullable(),
      title_pattern: z.string().nullable(),
      level: z.number(),
      required: z.boolean(),
      repeatable: z.boolean(),
      parent: z.string().nullable(),
    }),
  ),
  checks: z.array(z.object({ name: z.string().nullable(), message: z.string().nullable() })),
  lints: z.array(
    z.object({
      name: z.string().nullable(),
      message: z.string().nullable(),
      severity: z.string().nullable(),
    }),
  ),
  id_field: z.string().nullable(),
  status: statusSchema,
})

// The vault's override of a shipped schema: its file, its text, and the parts it names, each with
// the attributes it sets as written (`Severity` `Error`), so that the app does not parse the text.
const overrideSchema = z.object({
  path: z.string(),
  text: z.string(),
  parts: z.array(
    z.object({
      kind: z.string(),
      name: z.string(),
      attributes: z.array(z.object({ name: z.string(), value: z.string() })),
    }),
  ),
})

const shownSchema = z.object({
  id: z.string(),
  source: sourceSchema,
  path: z.string(),
  text: z.string(),
  // Null unless the schema is shipped and the vault overrides it. The summary and skeleton are
  // then those of the schema with the override applied.
  override: overrideSchema.nullable(),
  // Null when the schema cannot be used; `problem` says why.
  summary: summarySchema.nullable(),
  // The note a new note of this kind starts from.
  skeleton: z.string().nullable(),
  problem: z.string().nullable(),
})

const checkedSchema = z.object({
  problems: z.array(
    z.object({ file: z.string(), line: z.number(), column: z.number(), message: z.string() }),
  ),
})

const madeSchema = z.object({ id: z.string(), path: z.string() })

const vaultCheckSchema = z.object({
  format: z.literal('synapse-vault-check/v1'),
  violations: z.array(
    z.object({
      name: z.string(),
      message: z.string(),
      schema: z.string().nullable(),
      schema_source: sourceSchema.nullable(),
    }),
  ),
})

// A schema as the list of schemas gives it.
export type ListedSchema = z.infer<typeof listedSchema>
// The summary of a schema.
export type SchemaSummary = z.infer<typeof summarySchema>
// A schema with all that is shown of it.
export type ShownSchema = z.infer<typeof shownSchema>
// The vault's override of a shipped schema.
export type SchemaOverride = z.infer<typeof overrideSchema>
// A schema an agent made.
export type MadeSchema = z.infer<typeof madeSchema>

// A note that declares a schema and fails it, with its first problem.
export interface FailingNote {
  path: string
  message: string
}

// A schema as its page shows it: its row of the list, and its text and words.
export interface OpenedSchema {
  listed: ListedSchema
  shown: ShownSchema
}

function failure(args: readonly string[], stderr: string): Error {
  return new Error(stderr.trim() === '' ? `${args.join(' ')} failed` : stderr.trim())
}

function readJson<T>(args: readonly string[], stdout: string, schema: z.ZodType<T>): T {
  let json: unknown
  try {
    json = JSON.parse(stdout)
  } catch {
    throw new Error(`${args[0]} ${args[1]} did not answer JSON`)
  }
  const parsed = schema.safeParse(json)
  if (!parsed.success)
    throw new Error(`${args[0]} ${args[1]} answered a form this app does not know`)
  return parsed.data
}

// The answer of a call as the schema reads it. With `answersOnOne`, exit 1 with JSON on standard
// output is an answer too: the CLI found problems and says which. Throws with the CLI's own words
// when the call failed.
async function ask<T>(
  transport: Transport,
  args: string[],
  schema: z.ZodType<T>,
  options: { stdin?: string; answersOnOne?: boolean } = {},
): Promise<T> {
  const result = await transport.cli(
    'synapse',
    args,
    options.stdin === undefined ? undefined : { stdin: options.stdin },
  )
  const answered = result.code === 1 && options.answersOnOne === true && result.stdout.trim() !== ''
  if (result.code !== 0 && !answered) throw failure(args, result.stderr)
  return readJson(args, result.stdout, schema)
}

// Every schema: the vault's and the shipped ones, by id, with the number of notes that declare it.
export async function listSchemas(transport: Transport): Promise<ListedSchema[]> {
  return (await ask(transport, ['schema', 'list', '--json'], listSchema)).schemas
}

// A schema's text, what it asks for in words and the note a new note of its kind starts from.
// A schema that cannot be used still gives its text, with `problem` saying why.
export async function showSchema(transport: Transport, id: string): Promise<ShownSchema> {
  return ask(transport, ['schema', 'show', id, '--json'], shownSchema, { answersOnOne: true })
}

// The schema `id` with its row of the list, both asked for at the same time; null when there is no
// schema with that id.
export async function openSchema(transport: Transport, id: string): Promise<OpenedSchema | null> {
  const [all, shown] = await Promise.allSettled([listSchemas(transport), showSchema(transport, id)])
  if (all.status === 'rejected') throw all.reason
  const rows = all.value.filter((s) => s.id === id)
  const [first] = rows
  if (first === undefined) return null
  if (shown.status === 'rejected') throw shown.reason
  // The vault file and the shipped schema may share an id; the page is the one `show` found.
  const listed = rows.find((s) => s.source === shown.value.source) ?? first
  return { listed, shown: shown.value }
}

// What is wrong with a schema's text; none when it is fine. Throws when the check cannot run.
export async function checkSchema(transport: Transport, text: string): Promise<Problem[]> {
  const checked = await ask(transport, ['schema', 'check', '-', '--json'], checkedSchema, {
    stdin: text,
    answersOnOne: true,
  })
  return checked.problems.map((p) => ({
    severity: 'error',
    file: p.file === '' ? null : p.file,
    line: p.line,
    column: p.column,
    message: p.message,
  }))
}

// Writes a new schema of the kind (`meeting-note`) into the vault, as `{kind}/v1`.
export async function newSchema(transport: Transport, kind: string): Promise<MadeSchema> {
  const made = await ask(transport, ['schema', 'new', kind, '--json'], madeSchema)
  forgetSchemaRoles(transport)
  return made
}

// Saves the text of a vault schema over the text that was read. Refused when the file changed.
export async function saveSchema(
  transport: Transport,
  id: string,
  previous: string,
  text: string,
): Promise<string> {
  const written = await transport.writeSchema({ mode: 'replace', id, previous, text })
  forgetSchemaRoles(transport)
  return written.path
}

// Deletes a vault schema.
export async function deleteSchema(transport: Transport, id: string): Promise<string> {
  const written = await transport.writeSchema({ mode: 'delete', id })
  forgetSchemaRoles(transport)
  return written.path
}

// Writes a new override of the shipped schema `id`. Refused when the vault has one already.
export async function newOverride(transport: Transport, id: string, text: string): Promise<string> {
  const written = await transport.writeSchema({ mode: 'create', target: 'override', id, text })
  forgetSchemaRoles(transport)
  return written.path
}

// Saves the text of the vault's override of `id` over the text that was read. Refused when the
// file changed.
export async function saveOverride(
  transport: Transport,
  id: string,
  previous: string,
  text: string,
): Promise<string> {
  const written = await transport.writeSchema({
    mode: 'replace',
    target: 'override',
    id,
    previous,
    text,
  })
  forgetSchemaRoles(transport)
  return written.path
}

// Deletes the vault's override of `id`, so the shipped schema is used as it is again.
export async function deleteOverride(transport: Transport, id: string): Promise<string> {
  const written = await transport.writeSchema({ mode: 'delete', target: 'override', id })
  forgetSchemaRoles(transport)
  return written.path
}

// A part name as an override can name it: a section's title with its spaces as `_`. A derived
// check, whose name is words, cannot be named.
const PART_NAME = /^[A-Za-z][A-Za-z0-9_]*$/

// The definition name of a schema id: `vault-design-note/v1` is `Vault_Design_Note`, version 1.
function nameAndVersion(id: string): { name: string; version: string } {
  const at = id.lastIndexOf('/v')
  const kind = at < 0 ? id : id.slice(0, at)
  const name = kind
    .split('-')
    .map((word) => word.charAt(0).toUpperCase() + word.slice(1))
    .join('_')
  return { name, version: at < 0 ? '1' : id.slice(at + 2) }
}

// The text a new override of a shown schema starts from: `Override <Name> [Version => n] { }`,
// with the names of the schema's parts inside as comments, by kind, since an override names the
// parts it changes.
export function overrideStart(shown: Pick<ShownSchema, 'id' | 'summary'>): string {
  const { name, version } = nameAndVersion(shown.id)
  const summary = shown.summary
  const groups: [string, (string | null)[]][] =
    summary === null
      ? []
      : [
          ['Field', summary.fields.map((f) => f.name)],
          ['Section', summary.sections.map((s) => s.title?.replaceAll(' ', '_') ?? null)],
          ['Check', summary.checks.map((c) => c.name)],
          ['Lint', summary.lints.map((l) => l.name)],
        ]
  const lines = [
    `Override ${name} [Version => ${version}] {`,
    `   -- Name each part to change, with the attributes it sets, such as`,
    `   -- Lint No_Hard_Wrap [Severity => Error]; the others stay as ${shown.id} has them.`,
  ]
  for (const [kind, names] of groups) {
    const usable = names.filter((n): n is string => n !== null && PART_NAME.test(n))
    if (usable.length > 0) lines.push(`   -- ${kind}: ${usable.join(', ')}`)
  }
  lines.push('}', '')
  return lines.join('\n')
}

// How the notes that declare the schema fare: `notes` is their number, as `listSchemas` counts
// them, and the failing ones are those whose violations `vault-check` checked against it.
export async function failingNotes(transport: Transport, id: string): Promise<FailingNote[]> {
  const args = ['vault-check', '--format', 'json']
  const check = await ask(transport, args, vaultCheckSchema, { answersOnOne: true })
  const failing: FailingNote[] = []
  const seen = new Set<string>()
  for (const violation of check.violations) {
    if (violation.schema !== id || seen.has(violation.name)) continue
    seen.add(violation.name)
    failing.push({ path: violation.name, message: violation.message })
  }
  return failing
}

// Whether the schema ships with Synapse, which makes it read-only.
export function isShipped(listed: Pick<ListedSchema, 'source'>): boolean {
  return listed.source === 'package'
}

// Where a schema keeps a note's id and status: the name of its `Id` field, and its `Status` field
// or section. Null where the schema has no such part.
export interface SchemaRole {
  idField: string | null
  status: { field: string } | { section: string } | null
}

// The role of each schema that can be used, by schema id.
export type SchemaRoles = ReadonlyMap<string, SchemaRole>

// The roles of the schemas as the list gives them. A schema with a problem has none.
export function rolesOf(schemas: readonly ListedSchema[]): SchemaRoles {
  const roles = new Map<string, SchemaRole>()
  for (const schema of schemas) {
    if (schema.problem !== null) continue
    roles.set(schema.id, { idField: schema.id_field, status: schema.status })
  }
  return roles
}

// The roles are read once and kept until a schema is written from the app or the vault switched.
const rolesRead = new WeakMap<Transport, Promise<SchemaRoles>>()

// The roles of the vault's schemas, read once with `listSchemas`. A read that failed is not kept.
export function schemaRoles(transport: Transport): Promise<SchemaRoles> {
  const kept = rolesRead.get(transport)
  if (kept !== undefined) return kept
  const reading = listSchemas(transport).then(rolesOf)
  rolesRead.set(transport, reading)
  reading.catch(() => rolesRead.delete(transport))
  return reading
}

// Drops the kept roles, so that the next `schemaRoles` reads them again.
export function forgetSchemaRoles(transport: Transport): void {
  rolesRead.delete(transport)
}
