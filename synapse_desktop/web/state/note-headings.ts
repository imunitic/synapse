// How the Outline sidebar reaches the text and the headings of a note page: the page registers, per note path,
// how to scroll its body to a heading path and how to open the comment box under one, while it is
// on the page. The outline looks them up when a heading in it is clicked.

import { useSyncExternalStore } from 'react'

// What a shown note does for its headings.
export interface NoteHeadings {
  // Scrolls the note body to the heading with this doc-map path.
  scrollTo: (section: string) => void
  // Opens the comment box under the heading with this path.
  comment: (section: string) => void
}

// Kept on the global object, so that a copy of this module loaded again in development (a hot
// reload) finds the pages that registered with the one before.
const global = globalThis as typeof globalThis & {
  __synapseNoteHeadings?: Map<string, NoteHeadings>
}
global.__synapseNoteHeadings ??= new Map()
const registered = global.__synapseNoteHeadings

// Registers a note page's headings; what it returns unregisters them, if they are still the ones
// registered.
export function registerNoteHeadings(path: string, headings: NoteHeadings): () => void {
  registered.set(path, headings)
  return () => {
    if (registered.get(path) === headings) registered.delete(path)
  }
}

// The headings' actions of a note; null when the note is not shown.
export function noteHeadings(path: string): NoteHeadings | null {
  return registered.get(path) ?? null
}

// The rendered text of each note page's body, by note path, which the note's review compares its
// quotes with. Kept on the global object for the same reason as the registry.
const textGlobal = globalThis as typeof globalThis & {
  __synapseNoteTexts?: {
    texts: Map<string, { text: string }>
    listeners: Set<() => void>
  }
}
textGlobal.__synapseNoteTexts ??= { texts: new Map(), listeners: new Set() }
const { texts, listeners } = textGlobal.__synapseNoteTexts

function textsChanged(): void {
  for (const listener of listeners) listener()
}

// Keeps a note page's rendered text; what it returns drops it, if it is still the one kept.
export function publishNoteText(path: string, text: string): () => void {
  const kept = { text }
  texts.set(path, kept)
  textsChanged()
  return () => {
    if (texts.get(path) !== kept) return
    texts.delete(path)
    textsChanged()
  }
}

// The rendered text of the note's body, or null while no page shows it.
export function noteText(path: string): string | null {
  return texts.get(path)?.text ?? null
}

function onNoteTextChange(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

// The text of a note that is shown, kept current; null when there is none.
export function useNoteText(path: string): string | null {
  return useSyncExternalStore(onNoteTextChange, () => noteText(path))
}

// A heading a link asked for, by note path, until the note's page has it on the page and scrolls
// to it. Kept on the global object for the same reason as the registry.
const pendingGlobal = globalThis as typeof globalThis & {
  __synapsePendingHeadings?: Map<string, string>
}
pendingGlobal.__synapsePendingHeadings ??= new Map()
const pending = pendingGlobal.__synapsePendingHeadings

// Asks the page of the note at `path` to scroll to the heading with this doc-map path, now or once
// it shows the heading.
export function scrollWhenShown(path: string, section: string): void {
  pending.set(path, section)
}

// The heading a link asked the note at `path` to scroll to, if any, which is then forgotten.
export function takePendingHeading(path: string): string | null {
  const section = pending.get(path) ?? null
  pending.delete(path)
  return section
}

// The heading a link asked for, without forgetting it.
export function pendingHeading(path: string): string | null {
  return pending.get(path) ?? null
}
