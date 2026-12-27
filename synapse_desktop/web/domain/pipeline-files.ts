// A pipeline as one file: the export `synapse-pipeline export` writes, and what
// `synapse-pipeline import` says about one. An import is given the text of the export, never
// a path, since the page may run on another machine than the host.

import { z } from 'zod'
import type { CliResult, Transport } from '../../shared/transport.ts'
import type { DefinitionKind } from './definitions.ts'
import { parseProblems } from './pipelines.ts'
import type { Problem } from './pipelines.ts'

// A definition of an export, next to what this machine has under its name.
export interface ImportDefinition {
  kind: DefinitionKind
  name: string
  state: 'new' | 'same' | 'different'
  // Where it is here, or would be written.
  file: string
  text: string
  // The text of the definition here; null when there is none.
  here: string | null
  written: boolean
}

// What importing a pipeline file answers.
export interface ImportAnswer {
  pipeline: string
  exportedBy: string
  // False for a preview, and when the import stopped because a definition is different here.
  imported: boolean
  definitions: ImportDefinition[]
  warnings: string[]
  // Whether the imported pipeline can run; null when nothing was imported.
  checkPassed: boolean | null
  problems: Problem[]
}

// The Node host's socket takes messages up to 1 MiB, and the rest of the message needs room.
const MAX_IMPORT_BYTES = 900_000

const importSchema = z.object({
  format: z.literal('synapse-pipeline-import/v1'),
  pipeline: z.string(),
  exported_by: z.string(),
  imported: z.boolean(),
  definitions: z.array(
    z.object({
      kind: z.enum(['pipeline', 'system', 'agent', 'prompt']),
      name: z.string(),
      state: z.enum(['new', 'same', 'different']),
      file: z.string(),
      text: z.string(),
      here: z.string().nullable(),
      written: z.boolean(),
    }),
  ),
  warnings: z.array(z.string()),
  check_passed: z.boolean().nullable(),
})

// What the CLI said went wrong, without the `error: ` before each line. A warning may be about
// any definition file here, so it is no part of the reason.
function reasonOf(result: CliResult, otherwise: string): string {
  const lines = result.stderr.split('\n').filter((line) => !line.startsWith('warning:'))
  const reason = lines.map((line) => line.replace(/^error:\s*/, '')).join('\n')
  return reason.trim() || otherwise
}

async function runExport(transport: Transport, args: string[]): Promise<string> {
  const result = await transport.cli('synapse-pipeline', ['export', ...args])
  if (result.code !== 0) throw new Error(reasonOf(result, 'the pipeline could not be exported'))
  return result.stdout
}

// The text of the export. Throws with the reason when the pipeline cannot be exported, such as
// one that does not pass the check.
export function exportPipeline(transport: Transport, name: string): Promise<string> {
  return runExport(transport, [name])
}

// Writes the export to a file of the host's machine, which only the desktop window may ask for.
export async function exportPipelineTo(
  transport: Transport,
  name: string,
  path: string,
): Promise<void> {
  await runExport(transport, [name, '--out', path])
}

// The document `import --json` printed; null when it printed something else.
function readDocument(stdout: string): z.infer<typeof importSchema> | null {
  let json: unknown
  try {
    json = JSON.parse(stdout)
  } catch {
    return null
  }
  return importSchema.safeParse(json).data ?? null
}

async function runImport(
  transport: Transport,
  text: string,
  options: string[],
): Promise<ImportAnswer> {
  if (new TextEncoder().encode(JSON.stringify(text)).length > MAX_IMPORT_BYTES) {
    throw new Error(
      'This export is too large for the app. Import it in a terminal with synapse-pipeline import.',
    )
  }
  const result = await transport.cli('synapse-pipeline', ['import', '-', '--json', ...options], {
    stdin: text,
  })
  // The exit code is 1 too when the import stopped on a difference or the pipeline cannot run.
  const document = readDocument(result.stdout)
  if (document === null) {
    throw new Error(reasonOf(result, 'import answered in a format this app does not know'))
  }
  return {
    pipeline: document.pipeline,
    exportedBy: document.exported_by,
    imported: document.imported,
    definitions: document.definitions,
    warnings: document.warnings,
    checkPassed: document.check_passed,
    problems: parseProblems(result.stderr),
  }
}

// What an import of the text would do. Nothing is written. Throws with the reason when the text
// is not an export that can be imported here.
export function previewImport(transport: Transport, text: string): Promise<ImportAnswer> {
  return runImport(transport, text, ['--dry-run'])
}

// Imports the text, replacing only the definitions named. When another one is different here,
// nothing is written and the answer says `imported: false`.
export function importPipeline(
  transport: Transport,
  text: string,
  replace: readonly string[],
): Promise<ImportAnswer> {
  return runImport(transport, text, replace.length === 0 ? [] : ['--replace', ...replace])
}

// The definitions that stop the import: different here, and not chosen to be replaced.
export function unresolved(answer: ImportAnswer, replace: ReadonlySet<string>): ImportDefinition[] {
  return answer.definitions.filter((d) => d.state === 'different' && !replace.has(d.name))
}
