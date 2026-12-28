// A review of a vault note, written in the Outline sidebar and on the note page: comments anchored
// to a heading path from `synapse vault-doc-map`, or to the whole note, each of which may quote a
// piece of the note's text, gathered and sent to an agent as one prompt. Nothing here touches the
// note until the agent's run changes it.

import type { OutlineHeading } from './outline.ts'

// A comment on a note, kept until it is sent to an agent.
export interface NoteComment {
  id: string
  // The heading path the comment is on, as the doc-map names it; null for the whole note.
  section: string | null
  // Text of the note as the page renders it, which can differ from the markdown.
  quote?: string
  text: string
}

// The ids of the comments whose section is no longer a heading of the note.
export function orphaned(
  comments: readonly NoteComment[],
  outline: readonly OutlineHeading[],
): Set<string> {
  const paths = new Set(outline.map((heading) => heading.path))
  const ids = new Set<string>()
  for (const comment of comments) {
    if (comment.section !== null && !paths.has(comment.section)) ids.add(comment.id)
  }
  return ids
}

// The ids of the comments whose quote is no longer in the note's rendered text, compared without
// whitespace. None while there is no rendered text.
export function quoteGone(comments: readonly NoteComment[], rendered: string | null): Set<string> {
  const ids = new Set<string>()
  if (rendered === null) return ids
  const bare = (text: string) => text.replace(/\s+/g, '')
  const note = bare(rendered)
  for (const comment of comments) {
    if (comment.quote && !note.includes(bare(comment.quote))) ids.add(comment.id)
  }
  return ids
}

// How many comments each section has, by heading path; whole-note comments are not counted.
export function commentCounts(comments: readonly NoteComment[]): Map<string, number> {
  const counts = new Map<string, number>()
  for (const comment of comments) {
    if (comment.section === null) continue
    counts.set(comment.section, (counts.get(comment.section) ?? 0) + 1)
  }
  return counts
}

const QUOTE_RULE = [
  'A comment with quoted text is about that text only. The quote is the text as the page renders',
  'it, so find the place in the markdown yourself: links and formatting can make it differ.',
  'Change the quoted text, and nothing else that the comment does not ask for.',
].join('\n')

const RULE = [
  'To change the note, make each change with `synapse vault-edit`, which replaces one exact piece',
  'of text that occurs once in the note. Write the whole note back with `synapse vault-write` only',
  'when most of it changes. Afterwards, verify with `synapse vault-doc-map` that the heading count',
  "is what the changes require and that the note's size is plausible,",
  'rather than by re-reading the changed region.',
].join('\n')

function indented(text: string, by = '   '): string[] {
  return text
    .trim()
    .split('\n')
    .map((line) => `${by}${line}`)
}

// The prompt a note review is sent as: the opening, each comment numbered with its section (or
// the whole note), its quote and its text indented, a blank line between them, and the editing
// rules last. A comment whose section is gone says which section it was on, and one whose quote is
// gone says so.
export function composeNoteReview(
  path: string,
  comments: readonly NoteComment[],
  outline: readonly OutlineHeading[],
  rendered: string | null = null,
): string {
  const gone = orphaned(comments, outline)
  const unquoted = quoteGone(comments, rendered)
  const opening = [
    `Review of the vault note ${path}.`,
    "Please address each comment, then verify the note's structure.",
  ].join('\n')
  const parts = comments.map((comment, index) => {
    const section = gone.has(comment.id) ? null : comment.section
    const unsectioned = comment.quote ? 'Quoted text' : 'Whole note'
    const lines = [`${index + 1}. ${section === null ? unsectioned : `Section: ${section}`}`]
    if (gone.has(comment.id)) {
      lines.push(
        `   (This was about the section ${comment.section}, which is no longer in the note.)`,
      )
    }
    if (!comment.quote) return [...lines, ...indented(comment.text)]
    if (unquoted.has(comment.id)) {
      lines.push('   (The quoted text is no longer in the note as it was.)')
    }
    return [
      ...lines,
      '   Quote:',
      ...indented(comment.quote, '      '),
      '   Comment:',
      ...indented(comment.text),
    ]
  })
  const rules = comments.some((comment) => comment.quote) ? [QUOTE_RULE, RULE] : [RULE]
  return [opening, ...parts.map((lines) => lines.join('\n')), ...rules].join('\n\n')
}
