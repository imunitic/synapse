// How the Outline sidebar reaches the headings of a note page: the page registers, per note path,
// how to scroll its body to a heading path and how to open the comment box under one, while it is
// on the page. The outline looks them up when a heading in it is clicked.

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

export function noteHeadings(path: string): NoteHeadings | null {
  return registered.get(path) ?? null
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
