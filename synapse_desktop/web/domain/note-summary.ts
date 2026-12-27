// What a note is in a line, from its front matter: its id, its status, when it was updated and
// its tags. The rest of its properties are there to be opened, so that the text is not pushed
// down the page by a table of them.
//
// A note's id and status are where its schema says: its `Id` field, and its `Status` field or
// section. Without the schema's roles, or for a part the schema does not mark, they are read from
// `task_id`, `note_id` and `status`.

import { timeAgo } from './format.ts'
import type { SchemaRole, SchemaRoles } from './schemas.ts'

// What is said of a note above its body.
export interface NoteSummary {
  id: string | null
  status: string | null
  updated: string | null
  tags: string[]
}

// The text of a section of the note's body, by its title; null when the note has no such section.
export type SectionText = (title: string) => string | null

function text(value: unknown): string | null {
  return typeof value === 'string' && value.trim() !== '' ? value : null
}

function roleOf(
  found: Record<string, unknown>,
  roles: SchemaRoles | undefined,
): SchemaRole | undefined {
  const schema = text(found.schema)
  return schema === null ? undefined : roles?.get(schema)
}

// The id a note can be named by elsewhere: only a note that declares a schema has one, since the
// schema is what makes it an id and not just a property of that name.
export function schemaId(
  frontmatter: Record<string, unknown> | null | undefined,
  roles?: SchemaRoles,
): string | null {
  const found = frontmatter ?? {}
  return text(found.schema) === null ? null : idOf(found, roleOf(found, roles))
}

// The schema's `Id` field. Else, a task note has a task id and a note id, and the task id is the
// one it is known by.
function idOf(found: Record<string, unknown>, role: SchemaRole | undefined): string | null {
  const idField = role?.idField ?? null
  if (idField !== null) return text(found[idField])
  return text(found.task_id) ?? text(found.note_id)
}

function statusOf(
  found: Record<string, unknown>,
  role: SchemaRole | undefined,
  sectionText: SectionText | undefined,
): string | null {
  const status = role?.status ?? null
  if (status === null) return text(found.status)
  if ('field' in status) return text(found[status.field])
  return text(sectionText?.(status.section) ?? null)
}

// A note's id and status as its schema's roles place them, by the same rules as the summary; for
// the Vault panel's tree, which reads them from a search and not from a whole note.
export function idAndStatus(
  frontmatter: Record<string, unknown> | null | undefined,
  roles?: SchemaRoles,
  sectionText?: SectionText,
): { id: string | null; status: string | null } {
  const found = frontmatter ?? {}
  const role = roleOf(found, roles)
  return { id: idOf(found, role), status: statusOf(found, role, sectionText) }
}

// Reads the summary from the frontmatter, by the roles the note's schema gives its fields.
export function noteSummary(
  frontmatter: Record<string, unknown> | null | undefined,
  now: Date,
  roles?: SchemaRoles,
  sectionText?: SectionText,
): NoteSummary {
  const found = frontmatter ?? {}
  const role = roleOf(found, roles)
  const updated = text(found.updated)
  const ago = updated === null ? '' : timeAgo(updated, now)
  return {
    id: idOf(found, role),
    status: statusOf(found, role, sectionText),
    updated: ago === '' ? null : ago,
    tags: Array.isArray(found.tags)
      ? found.tags.filter((tag): tag is string => typeof tag === 'string')
      : [],
  }
}

// A schema names a section as its parts are named, with `_` for a space: `Alternatives_considered`.
function sameTitle(heading: string, title: string): boolean {
  const plain = (words: string) => words.replace(/_/g, ' ').trim().toLowerCase()
  return plain(heading) === plain(title)
}

// The sections of a note's body: the text under a `##` heading up to the next heading of that
// level or higher, trimmed. Headings inside fenced code are not headings.
export function sectionTextOf(body: string): SectionText {
  return (title) => {
    let inside = false
    let fenced = false
    const kept: string[] = []
    for (const line of body.split(/\r?\n/)) {
      if (/^\s*(```|~~~)/.test(line)) fenced = !fenced
      const heading = fenced ? null : /^(#{1,2})[ \t]+(.+?)[ \t]*#*[ \t]*$/.exec(line)
      if (heading !== null) {
        if (inside) break
        inside = heading[1] === '##' && sameTitle(heading[2] ?? '', title)
        continue
      }
      if (inside) kept.push(line)
    }
    return inside ? kept.join('\n').trim() : null
  }
}
