// What a person types in the Run dialog, and what it becomes: a JSON value. A pipeline that
// declares its `Input` checks it, and may fill its one text field from a sentence. Pure, so the
// dialog only has to show it.

import type { CliResult } from '../../shared/transport.ts'
import type { SessionFolders } from '../state/session-folders.ts'
import { TERMINAL_LABELS, terminalName, type Page, type TerminalSession } from '../state/state.ts'

// A sentence, which is sent as a JSON string, or JSON for a pipeline that expects an object.
export type InputMode = 'text' | 'json'

// The input typed for a run, or why it is not usable.
export type RunInput = { ok: true; value: unknown } | { ok: false; error: string }

// The input the text stands for. A text box with nothing in it is no input, which is not the
// same as an empty object or an empty string.
export function runInput(mode: InputMode, text: string, json: string): RunInput {
  if (mode === 'text') {
    return { ok: true, value: text.trim() === '' ? undefined : text.trim() }
  }
  try {
    return { ok: true, value: JSON.parse(json) as unknown }
  } catch (error) {
    return { ok: false, error: `The input is not valid JSON: ${String(error)}` }
  }
}

// The input as the prompt preview asks for it: JSON text, or nothing while there is none or
// while the JSON is not whole.
export function previewInput(input: RunInput): string | undefined {
  if (!input.ok || input.value === undefined) return undefined
  return JSON.stringify(input.value)
}

// Why a pipeline cannot be run interactively, from what `check --interactive` said, or null
// when it can. The warnings it prints beside are not the reason.
export function interactiveProblem(result: CliResult): string | null {
  if (result.code === 0) return null
  const lines = result.stderr
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line !== '' && !line.startsWith('warning:'))
  return lines.length > 0
    ? lines.map((line) => line.replace(/^error: /, '')).join(' ')
    : 'This pipeline cannot be run interactively.'
}

// The folder an interactive run works in is kept for each pipeline too, and is the default folder
// of the terminals where none was kept.
const folderKey = (pipeline: string) => `run-folder:${pipeline}`

// The folder last used for this pipeline, else `fallback`.
export function readFolder(
  storage: Pick<Storage, 'getItem'>,
  pipeline: string,
  fallback: string,
): string {
  try {
    return storage.getItem(folderKey(pipeline)) ?? fallback
  } catch {
    return fallback
  }
}

// Keeps the folder for this pipeline; an empty one is forgotten.
export function writeFolder(
  storage: Pick<Storage, 'setItem' | 'removeItem'>,
  pipeline: string,
  folder: string,
): void {
  try {
    if (folder.trim() === '') storage.removeItem(folderKey(pipeline))
    else storage.setItem(folderKey(pipeline), folder.trim())
  } catch {
    // The folder is only a convenience.
  }
}

// The folders recorded for a terminal session, by its id.
export type FoldersOf = (session: string) => SessionFolders | null

// The folder a run dialog starts with when a harness is on screen, and which harness it is from.
export interface FolderPrefill {
  folder: string
  source: string
}

// The folder a terminal's running harness works in, and its label; null when it has none. A shell
// has one only once a harness's conversation was detected in it.
function harnessOf(
  session: TerminalSession,
  foldersOf: FoldersOf,
): { folder: string; label: string } | null {
  if (session.ended === true || session.kind === 'Pipeline') return null
  const recorded = foldersOf(session.id)
  const detected = recorded?.source !== undefined ? recorded : null
  let folder: string
  let harness: string
  if (session.kind === 'Shell') {
    if (detected === null) return null
    folder = detected.folder
    harness = detected.harness === undefined ? 'A harness' : TERMINAL_LABELS[detected.harness]
  } else {
    folder = detected?.folder ?? session.cwd
    harness = TERMINAL_LABELS[session.kind]
  }
  // The home folder is no folder to prefill or warn of.
  if (folder.trim() === '') return null
  return { folder, label: `${harness} in ${terminalName(session)}` }
}

// The folder of the harness on the Terminals page, when that is the page shown and its tab has one.
export function folderPrefill(
  page: Page | undefined,
  activeTerminal: string | null,
  terminals: TerminalSession[],
  foldersOf: FoldersOf,
): FolderPrefill | null {
  if (page?.kind !== 'terminals' || activeTerminal === null) return null
  const session = terminals.find((terminal) => terminal.id === activeTerminal)
  const harness = session === undefined ? null : harnessOf(session, foldersOf)
  return harness === null ? null : { folder: harness.folder, source: harness.label }
}

// The labels of the running harnesses that work in a folder, in the terminals' order.
export function harnessesInFolder(
  folder: string,
  terminals: TerminalSession[],
  foldersOf: FoldersOf,
): string[] {
  if (folder.trim() === '') return []
  return terminals.flatMap((session) => {
    const harness = harnessOf(session, foldersOf)
    return harness !== null && sameFolder(harness.folder, folder) ? [harness.label] : []
  })
}

// Whether two folders are the same, whatever the spaces around them and a trailing separator.
export function sameFolder(a: string, b: string): boolean {
  const plain = (folder: string) => {
    const trimmed = folder.trim()
    return trimmed.length > 1 && /[/\\]$/.test(trimmed) ? trimmed.slice(0, -1) : trimmed
  }
  return plain(a) === plain(b)
}
