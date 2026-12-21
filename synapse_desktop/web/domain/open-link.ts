// What a link of the app opens: the page it names, with the run dialog over it for a link to
// a run, or a sentence saying why there is none. Everything here only reads.

import type { Transport } from '../../shared/transport.ts'
import type { Page } from '../state/state.ts'
import { readAppLink, type LinkTarget, type RunPrefill } from './app-link.ts'
import { listDefinitions } from './definitions.ts'
import { runsFolder } from './executions.ts'
import { listNotes, notesWithId } from './notes.ts'
import { schemaRoles } from './schemas.ts'

export type LinkOutcome =
  | { kind: 'show'; page: Page; run?: { pipeline: string; prefill: RunPrefill } }
  | { kind: 'problem'; message: string }

function problem(message: string): LinkOutcome {
  return { kind: 'problem', message }
}

async function findPipeline(transport: Transport, name: string): Promise<LinkOutcome> {
  const definitions = await listDefinitions(transport)
  const found = definitions.find((d) => d.kind === 'pipeline' && d.name === name)
  if (found === undefined) return problem(`There is no pipeline ${name}.`)
  return {
    kind: 'show',
    page: { kind: 'definition', definition: 'pipeline', name, path: found.path },
  }
}

async function findExecution(transport: Transport, id: string): Promise<LinkOutcome> {
  const folder = await runsFolder(transport)
  // Before the first run there is no folder of them.
  const entries = folder === null ? [] : await transport.readDir(folder).catch(() => [])
  if (!entries.some((entry) => entry.isDir && entry.name === id)) {
    return problem(`There is no run ${id}.`)
  }
  return { kind: 'show', page: { kind: 'execution', id } }
}

async function findNote(transport: Transport, note: string): Promise<LinkOutcome> {
  if (/^[A-Za-z][A-Za-z0-9]*-[0-9]+$/.test(note)) {
    // Without the schemas' roles the id is still looked for as `note_id` and `task_id`.
    const roles = await schemaRoles(transport).catch(() => undefined)
    const [first, ...others] = await notesWithId(transport, note, roles)
    if (others.length > 0) return problem(`${others.length + 1} notes have the id ${note}.`)
    if (first !== undefined) return { kind: 'show', page: { kind: 'note', path: first } }
  }
  // A file system can list a name with its accents as characters of their own.
  const wanted = note.normalize('NFC')
  const paths = await listNotes(transport)
  const named = (name: string) => paths.find((path) => path.normalize('NFC') === name)
  const path = named(wanted) ?? named(`${wanted}.md`)
  if (path === undefined) return problem(`There is no note ${note}.`)
  return { kind: 'show', page: { kind: 'note', path } }
}

async function findRun(
  transport: Transport,
  pipeline: string,
  prefill: RunPrefill,
): Promise<LinkOutcome> {
  const found = await findPipeline(transport, pipeline)
  return found.kind === 'show' ? { ...found, run: { pipeline, prefill } } : found
}

function find(transport: Transport, target: LinkTarget): Promise<LinkOutcome> {
  switch (target.kind) {
    case 'note':
      return findNote(transport, target.note)
    case 'execution':
      return findExecution(transport, target.id)
    case 'pipeline':
      return findPipeline(transport, target.name)
    case 'run':
      return findRun(transport, target.pipeline, target.prefill)
  }
}

export async function resolveAppLink(transport: Transport, link: string): Promise<LinkOutcome> {
  const read = readAppLink(link)
  if (!read.ok) return problem(`The app does not understand this link: ${read.problem}`)
  try {
    return await find(transport, read.target)
  } catch (error) {
    const reason = error instanceof Error ? error.message : String(error)
    return problem(`The link could not be opened: ${reason}`)
  }
}
