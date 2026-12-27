// The app's own links, `synapse://<kind>/<value>`: what one asks to see, or what is
// wrong with it. A link can come from anywhere, so everything in it is checked as if
// a stranger had typed it. Nothing is looked up here. A link for a run also fills in the
// run dialog:
// `synapse://run/<pipeline>?input=<json>&name=<text>&folder=<path>&terminal=<yes|no>`.
// A note link can name one of its sections after a `#`: `synapse://note/<id>#<heading>`.

import { isAbsolutePath } from './vaults.ts'

// What a link fills the run dialog with; a member that is absent was not given.
export interface RunPrefill {
  input?: unknown
  name?: string
  folder?: string
  // Whether the run is to be in a terminal.
  terminal?: boolean
}

// What a `synapse://` link points at.
export type LinkTarget =
  // `heading` is a heading's path below the note's title (`Approach::Alternatives considered`), or
  // its last part alone.
  | { kind: 'note'; note: string; heading?: string }
  | { kind: 'execution'; id: string }
  | { kind: 'pipeline'; name: string }
  | { kind: 'run'; pipeline: string; prefill: RunPrefill }
  | { kind: 'view'; id: string }
  | { kind: 'report'; id: string }
  | { kind: 'schema'; id: string }

const KINDS = ['note', 'execution', 'pipeline', 'run', 'view', 'report', 'schema'] as const
type Kind = (typeof KINDS)[number]

function isKind(text: string): text is Kind {
  return (KINDS as readonly string[]).includes(text)
}

// `problem` is a sentence that goes on after a colon.
export type ReadLink = { ok: true; target: LinkTarget } | { ok: false; problem: string }

const MAX_LENGTH = 100_000
// As many as the run dialog takes.
const MAX_NAME_LENGTH = 120
const CONTROL = /\p{Cc}/u

function refused(problem: string): ReadLink {
  return { ok: false, problem }
}

function decoded(text: string): string | null {
  try {
    return decodeURIComponent(text)
  } catch {
    return null
  }
}

type ReadPrefill = { ok: true; prefill: RunPrefill } | { ok: false; problem: string }

// Adds one parameter to `prefill`, or answers what is wrong with it.
function addParameter(prefill: RunPrefill, key: keyof RunPrefill, value: string): string | null {
  switch (key) {
    case 'input':
      try {
        const input: unknown = JSON.parse(value)
        if (input !== null) prefill.input = input
        return null
      } catch {
        return 'the input in it is not JSON.'
      }
    case 'name':
      if (value.trim() === '') return 'the name in it is blank.'
      if (value.length > MAX_NAME_LENGTH) {
        return `the name in it is longer than ${MAX_NAME_LENGTH} characters.`
      }
      if (CONTROL.test(value)) return 'the name in it has a control character.'
      prefill.name = value
      return null
    case 'folder':
      if (CONTROL.test(value)) return 'the folder in it has a control character.'
      // On Windows, looking at a network folder can already send the person's sign-in to another
      // computer. Windows takes either slash, also mixed, and a network path after ~/ replaces
      // the home folder.
      if (/^(?:~[\\/])?[\\/]{2}/.test(value)) return 'the folder in it is on the network.'
      if (!isAbsolutePath(value)) return 'the folder in it is not a full path.'
      prefill.folder = value
      return null
    case 'terminal':
      if (value !== 'yes' && value !== 'no') return 'the terminal in it is neither yes nor no.'
      prefill.terminal = value === 'yes'
      return null
  }
}

// Not read with `URLSearchParams`, which turns a + into a space.
function readPrefill(extra: string): ReadPrefill {
  if (extra.includes('#')) return { ok: false, problem: 'a link to a run has nothing after a #.' }
  const prefill: RunPrefill = {}
  const seen = new Set<string>()
  const query = extra.slice(1)
  for (const parameter of query === '' ? [] : query.split('&')) {
    const [key = ''] = parameter.split('=', 1)
    if (key !== 'input' && key !== 'name' && key !== 'folder' && key !== 'terminal') {
      return { ok: false, problem: `it gives "${key}", which a link to a run cannot set.` }
    }
    if (seen.has(key)) return { ok: false, problem: `it gives the ${key} twice.` }
    seen.add(key)
    const value = decoded(parameter.slice(key.length + 1))
    if (value === null) {
      return { ok: false, problem: `the ${key} in it is not encoded correctly.` }
    }
    const problem = addParameter(prefill, key, value)
    if (problem !== null) return { ok: false, problem }
  }
  return { ok: true, prefill }
}

function isPipelineName(text: string): boolean {
  return /^[A-Za-z][A-Za-z0-9_]*$/.test(text)
}

// Not read with `URL`, which treats a scheme it does not know differently between engines.
export function readAppLink(link: string): ReadLink {
  if (link.length > MAX_LENGTH) return refused('it is longer than 100 000 characters.')
  const parts = /^synapse:\/\/([^/?#]*)(?:\/([^?#]*))?([^]*)$/i.exec(link)
  if (parts === null) return refused('it does not start with synapse://.')
  const [, kind = '', encoded = '', extra = ''] = parts
  if (!isKind(kind)) return refused(`it asks for "${kind}", which the app does not know.`)

  const named = kind === 'run' ? 'pipeline' : kind
  const value = decoded(encoded.replace(/\/$/, ''))
  if (value === null) return refused(`the ${named} in it is not encoded correctly.`)
  if (value === '') {
    return refused(`it does not say which ${named} to ${kind === 'run' ? 'run' : 'show'}.`)
  }
  if (CONTROL.test(value)) return refused(`the ${named} in it has a control character.`)
  // A note link may name a section after a `#`; only a link for a run takes a `?`.
  const heading = kind === 'note' && extra.startsWith('#') ? decoded(extra.slice(1)) : undefined
  if (heading === null) return refused('the heading in it is not encoded correctly.')
  if (heading !== undefined && (heading.trim() === '' || CONTROL.test(heading))) {
    return refused('the heading in it is empty or has a control character.')
  }
  if (extra !== '' && kind !== 'run' && heading === undefined) {
    return refused(`a link to this kind of page has nothing after a ? or a #.`)
  }

  switch (kind) {
    case 'note':
      return {
        ok: true,
        target: heading === undefined ? { kind, note: value } : { kind, note: value, heading },
      }
    case 'view':
    case 'report':
      // The rule for the name of a view or a report, as for a pipeline.
      if (!isPipelineName(value)) return refused(`"${value}" is not the name of a ${kind}.`)
      return { ok: true, target: { kind, id: value } }
    case 'schema':
      // `{kind}/v{n}`, as `synapse schema` names a schema.
      if (!/^[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+)+$/.test(value)) {
        return refused(`"${value}" is not the id of a schema.`)
      }
      return { ok: true, target: { kind, id: value } }
    case 'execution':
      // The engine's own rule for the id of a run.
      if (!/^[A-Za-z0-9_-]{1,64}$/.test(value)) return refused(`"${value}" is not the id of a run.`)
      return { ok: true, target: { kind, id: value } }
    case 'pipeline':
      if (!isPipelineName(value)) return refused(`"${value}" is not the name of a pipeline.`)
      return { ok: true, target: { kind, name: value } }
    case 'run': {
      if (!isPipelineName(value)) return refused(`"${value}" is not the name of a pipeline.`)
      const read = readPrefill(extra)
      if (!read.ok) return read
      return { ok: true, target: { kind, pipeline: value, prefill: read.prefill } }
    }
  }
}
