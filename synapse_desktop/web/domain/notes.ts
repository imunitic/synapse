// The notes of the vault, as `synapse vault-list`, `vault-read`, `vault-search-text`,
// `vault-links` and `vault-backlinks` give them: the folder tree, a note with its
// frontmatter and body, and the links between notes. Everything here only reads.

import { parse as parseYaml } from 'yaml'
import type { Transport } from '../../shared/transport.ts'
import { timeAgo } from './format.ts'
import { idAndStatus } from './note-summary.ts'
import { schemaRoles, type SchemaRoles } from './schemas.ts'
import { runView, searchRule, type SearchSection } from './views.ts'

async function vault(transport: Transport, args: string[], stdin?: string): Promise<string> {
  const result = await transport.cli('synapse', args, stdin === undefined ? undefined : { stdin })
  if (result.code !== 0) {
    throw new Error(result.stderr.trim() === '' ? `${args[0]} failed` : result.stderr.trim())
  }
  return result.stdout
}

function lines(text: string): string[] {
  return text.split('\n').filter((line) => line !== '')
}

// The path of every note, as the vault gives them.
export async function listNotes(transport: Transport): Promise<string[]> {
  return lines(await vault(transport, ['vault-list']))
}

export interface NoteDetails {
  id: string | null
  status: string | null
  // The ISO time as written.
  updated: string | null
}

export interface NoteRow {
  path: string
  details: NoteDetails
}

const FRONTMATTER = 'frontmatter.'

// A note's details from the fields of a search: its id and status where its schema's roles put
// them, as the note page reads them (`note-summary.ts`), and the update time only when it reads as a
// date. `sectionStatus` is the text of the section that holds the note's status, for a schema
// whose status is a section.
export function detailsOf(
  fields: Readonly<Record<string, unknown>>,
  roles: SchemaRoles = new Map(),
  sectionStatus: string | null = null,
): NoteDetails {
  const frontmatter: Record<string, unknown> = {}
  for (const [key, value] of Object.entries(fields)) {
    if (key.startsWith(FRONTMATTER)) frontmatter[key.slice(FRONTMATTER.length)] = value
  }
  const { id, status } = idAndStatus(frontmatter, roles, () => sectionStatus)
  const updated = frontmatter.updated
  return {
    id,
    status,
    updated: typeof updated === 'string' && !Number.isNaN(Date.parse(updated)) ? updated : null,
  }
}

const DETAIL_FIELDS = [
  'frontmatter.schema',
  'frontmatter.note_id',
  'frontmatter.task_id',
  'frontmatter.status',
  'frontmatter.updated',
] as const

// The first line of a section's text with words on it: a status section holds its status there.
function firstLine(text: unknown): string | null {
  if (typeof text !== 'string') return null
  return (
    text
      .split('\n')
      .map((line) => line.trim())
      .find((line) => line !== '') ?? null
  )
}

// The status of each note whose schema keeps its status in a section, by path: one search per
// section title, over the notes of the schemas that use it. Nothing when it cannot be read.
async function sectionStatuses(
  transport: Transport,
  roles: SchemaRoles,
): Promise<Map<string, string>> {
  const schemasBySection = new Map<string, string[]>()
  for (const [schema, role] of roles) {
    if (role.status === null || !('section' in role.status)) continue
    // A schema names a section with `_` for a space, as its parts are named.
    const title = role.status.section.replace(/_/g, ' ')
    schemasBySection.set(title, [...(schemasBySection.get(title) ?? []), schema])
  }
  const statuses = new Map<string, string>()
  await Promise.all(
    [...schemasBySection].map(async ([title, schemas]) => {
      const field = `body.sections.${title}.text`
      const rule = { in: [{ var: 'frontmatter.schema' }, schemas] }
      const rows = await searchRule(transport, rule, [field]).catch(() => [])
      for (const row of rows) {
        const status = firstLine(row.fields[field])
        if (status !== null) statuses.set(row.path, status)
      }
    }),
  )
  return statuses
}

// Every note with its details. The schemas' roles name the fields that hold an id or a status;
// without them, the notes are read by `note_id`, `task_id` and `status`.
export async function listNoteDetails(transport: Transport): Promise<NoteRow[]> {
  const roles: SchemaRoles = await schemaRoles(transport).catch(() => new Map())
  const fields = new Set<string>(DETAIL_FIELDS)
  for (const role of roles.values()) {
    if (role.idField !== null) fields.add(`${FRONTMATTER}${role.idField}`)
    if (role.status !== null && 'field' in role.status) {
      fields.add(`${FRONTMATTER}${role.status.field}`)
    }
  }
  const [rows, statuses] = await Promise.all([
    searchRule(transport, true, [...fields]),
    sectionStatuses(transport, roles),
  ])
  return rows.map((row) => ({
    path: row.path,
    details: detailsOf(row.fields, roles, statuses.get(row.path) ?? null),
  }))
}

// The line under a note's name: its id, status and how long ago it was updated, joined by ` · `,
// or null when it has none of them.
export function detailsLine(details: NoteDetails, now: Date): string | null {
  const parts = [
    details.id,
    details.status,
    details.updated === null ? null : timeAgo(details.updated, now),
  ].filter((part): part is string => part !== null && part !== '')
  return parts.length === 0 ? null : parts.join(' · ')
}

// A note's name: the file's name without `.md`, which is how a wikilink names it.
export function titleOf(path: string): string {
  const name = path.slice(path.lastIndexOf('/') + 1)
  return name.endsWith('.md') ? name.slice(0, -3) : name
}

export interface TreeNote {
  name: string
  path: string
  details: NoteDetails
}

export interface TreeFolder {
  name: string
  path: string
  folders: TreeFolder[]
  notes: TreeNote[]
}

// How the notes inside each folder are ordered: by name or by update time, either way round.
export interface TreeSort {
  key: 'name' | 'updated'
  descending: boolean
}

export const SORT_BY_NAME: TreeSort = { key: 'name', descending: false }

// Two notes of one folder in the order the sort asks for. By update time, notes without one come
// after the dated ones whatever the direction, and equal times go by name.
function compareNotes(sort: TreeSort): (a: TreeNote, b: TreeNote) => number {
  const byName = (a: TreeNote, b: TreeNote) => a.name.localeCompare(b.name)
  if (sort.key === 'name') {
    return sort.descending ? (a, b) => byName(b, a) : byName
  }
  const time = (note: TreeNote) =>
    note.details.updated === null ? null : Date.parse(note.details.updated)
  return (a, b) => {
    const at = time(a)
    const bt = time(b)
    if (at === null && bt === null) return byName(a, b)
    if (at === null) return 1
    if (bt === null) return -1
    return (sort.descending ? bt - at : at - bt) || byName(a, b)
  }
}

// The notes as folders of folders and notes, every note with its details. Folders come first, in
// name order; the notes of each folder are in the order of `sort`, after the folder's index and
// readme.
export function buildTree(notes: readonly NoteRow[], sort: TreeSort = SORT_BY_NAME): TreeFolder {
  const root: TreeFolder = { name: '', path: '', folders: [], notes: [] }
  for (const { path, details } of notes) {
    const parts = path.split('/')
    let folder = root
    for (const [i, part] of parts.slice(0, -1).entries()) {
      const at = parts.slice(0, i + 1).join('/')
      let next = folder.folders.find((f) => f.path === at)
      if (next === undefined) {
        next = { name: part, path: at, folders: [], notes: [] }
        folder.folders.push(next)
      }
      folder = next
    }
    folder.notes.push({ name: titleOf(path), path, details })
  }
  const front = (note: TreeNote) => (note.name === 'Index' || note.name === 'README' ? 0 : 1)
  const compare = compareNotes(sort)
  const order = (folder: TreeFolder) => {
    folder.folders.sort((a, b) => a.name.localeCompare(b.name))
    folder.notes.sort((a, b) => front(a) - front(b) || compare(a, b))
    folder.folders.forEach(order)
  }
  order(root)
  return root
}

// The paths of the notes whose id is the query, or ends in `-` and the query, both in lower case:
// `035` finds `synapse-035` and `core-035`. Equal ids come first, then the others, each sorted
// by id. Notes without an id never match.
export function idMatches(rows: readonly NoteRow[], query: string): string[] {
  const wanted = query.toLowerCase()
  if (wanted === '') return []
  const equal: { id: string; path: string }[] = []
  const suffix: { id: string; path: string }[] = []
  for (const { path, details } of rows) {
    if (details.id === null) continue
    const id = details.id.toLowerCase()
    if (id === wanted) equal.push({ id, path })
    else if (id.endsWith(`-${wanted}`)) suffix.push({ id, path })
  }
  const byId = (a: { id: string }, b: { id: string }) => a.id.localeCompare(b.id)
  return [...equal.sort(byId), ...suffix.sort(byId)].map((match) => match.path)
}

export interface SearchHit {
  path: string
  score: number
}

// The rows of `vault-search-text`: path, score and the lines that matched.
export function parseHits(text: string): SearchHit[] {
  return lines(text).flatMap((line) => {
    const [path, score] = line.split('\t')
    const value = Number(score)
    return path === undefined || path === '' || Number.isNaN(value) ? [] : [{ path, score: value }]
  })
}

// The notes that match the words, best first.
export async function searchNotes(transport: Transport, query: string): Promise<SearchHit[]> {
  const hits = parseHits(await vault(transport, ['vault-search-text', query]))
  return hits.sort((a, b) => b.score - a.score)
}

// The notes whose text has the query exactly as it is typed, the frontmatter included, so
// that an id such as `note-002` finds its note. The match is case-sensitive, since the rule
// language has no way to lower the case.
export async function searchExact(transport: Transport, query: string): Promise<string[]> {
  const rule = JSON.stringify({ in: [query, { var: 'content' }] })
  const rows = lines(await vault(transport, ['vault-search', '--fields', 'title'], rule))
  return rows.map((row) => row.split('\t')[0] ?? '').filter((path) => path !== '')
}

// The notes that have the id in their frontmatter: in the `Id` field of any schema, or as
// `note_id` or `task_id`.
export async function notesWithId(
  transport: Transport,
  id: string,
  roles: SchemaRoles = new Map(),
): Promise<string[]> {
  const names = new Set(['note_id', 'task_id'])
  for (const role of roles.values()) if (role.idField !== null) names.add(role.idField)
  const vars = [...names].map((name) => `frontmatter.${name}`)
  const rule = JSON.stringify({ or: vars.map((field) => ({ '==': [{ var: field }, id] })) })
  const rows = lines(await vault(transport, ['vault-search', '--fields', vars.join(',')], rule))
  return rows.map((row) => row.split('\t')[0] ?? '').filter((path) => path !== '')
}

export interface SearchGroups {
  // The notes whose id is the query, or ends in `-` and the query.
  id: string[]
  // The other notes with the exact text, in the order of the ranked search where it has them.
  exact: string[]
  // The other notes the ranked search found, best first.
  related: string[]
  // What went wrong with the exact or the ranked search, or null when it worked.
  exactError: string | null
  relatedError: string | null
}

// The three groups, each note only in the first group that has it: id, then exact, then related.
export function groupHits(
  id: readonly string[],
  exact: readonly string[],
  ranked: readonly SearchHit[],
): SearchGroups {
  const inId = new Set(id)
  const isExact = new Set(exact.filter((path) => !inId.has(path)))
  const rankedPaths = ranked.map((hit) => hit.path).filter((path) => !inId.has(path))
  const inRanked = new Set(rankedPaths)
  const unranked = [...isExact]
    .filter((path) => !inRanked.has(path))
    .sort((a, b) => titleOf(a).localeCompare(titleOf(b)))
  return {
    id: [...id],
    exact: [...rankedPaths.filter((path) => isExact.has(path)), ...unranked],
    related: rankedPaths.filter((path) => !isExact.has(path)),
    exactError: null,
    relatedError: null,
  }
}

function errorText(reason: unknown): string {
  return reason instanceof Error ? reason.message : String(reason)
}

// The id match over the rows read with the tree, and both searches at once. A search that
// fails gives its error and no notes, and the other groups still show.
export async function searchGroups(
  transport: Transport,
  query: string,
  rows: readonly NoteRow[],
): Promise<SearchGroups> {
  const [exact, ranked] = await Promise.allSettled([
    searchExact(transport, query),
    searchNotes(transport, query),
  ])
  const groups = groupHits(
    idMatches(rows, query),
    exact.status === 'fulfilled' ? exact.value : [],
    ranked.status === 'fulfilled' ? ranked.value : [],
  )
  return {
    ...groups,
    exactError: exact.status === 'rejected' ? errorText(exact.reason) : null,
    relatedError: ranked.status === 'rejected' ? errorText(ranked.reason) : null,
  }
}

export interface Note {
  path: string
  title: string
  // The frontmatter as it parses, or null when there is none or it does not parse.
  frontmatter: Record<string, unknown> | null
  body: string
}

// A note's text split into its frontmatter and its body.
export function parseNote(path: string, raw: string): Note {
  const fallback = { path, title: titleOf(path), frontmatter: null, body: raw }
  const match = /^---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/.exec(raw)
  if (match === null) return fallback
  let data: unknown
  try {
    data = parseYaml(match[1] ?? '')
  } catch {
    return fallback
  }
  if (typeof data !== 'object' || data === null || Array.isArray(data)) return fallback
  const frontmatter = data as Record<string, unknown>
  const title = typeof frontmatter.title === 'string' ? frontmatter.title : titleOf(path)
  return { path, title, frontmatter, body: raw.slice(match[0].length) }
}

export async function readNote(transport: Transport, path: string): Promise<Note> {
  return parseNote(path, await vault(transport, ['vault-read', path]))
}

// The notes a note links to, as paths.
export async function noteLinks(transport: Transport, path: string): Promise<string[]> {
  return lines(await vault(transport, ['vault-links', path]))
}

export interface Backlink {
  path: string
  count: number
}

// The notes that link to a note, and how many times each does.
export async function noteBacklinks(transport: Transport, path: string): Promise<Backlink[]> {
  return lines(await vault(transport, ['vault-backlinks', path])).flatMap((line) => {
    const [from, count] = line.split('\t')
    return from === undefined ? [] : [{ path: from, count: Number(count) || 1 }]
  })
}

// Note names to the paths that have them, since two folders can hold the same name.
export function nameIndex(paths: readonly string[]): Map<string, string[]> {
  const index = new Map<string, string[]>()
  for (const path of paths) {
    const name = titleOf(path)
    index.set(name, [...(index.get(name) ?? []), path])
  }
  return index
}

// The path a wikilink target names: the one the note itself links to when there
// are several of that name, else the first.
export function resolveLink(
  index: ReadonlyMap<string, string[]>,
  target: string,
  linked: ReadonlySet<string>,
): string | null {
  const name = target.endsWith('.md') ? target.slice(0, -3) : target
  const candidates = index.get(name) ?? index.get(name.slice(name.lastIndexOf('/') + 1)) ?? []
  return candidates.find((path) => linked.has(path)) ?? candidates[0] ?? null
}

// The scheme a rewritten wikilink gets, which the page turns into a note.
export const WIKILINK = 'wikilink:'

// `[[Target#Heading|Alias]]` as a Markdown link to `wikilink:Target`, left alone
// inside code, so that the page can send it to the note.
export function linkifyWikilinks(body: string): string {
  const link = (text: string) =>
    text.replace(/\[\[([^\]|#\n]+)(?:#[^\]|\n]*)?(?:\|([^\]\n]+))?\]\]/g, (_all, target, alias) => {
      const label = (alias ?? target).trim()
      return `[${label}](${WIKILINK}${encodeURIComponent(String(target).trim())})`
    })
  // Fenced blocks and inline code are kept as they are.
  return body
    .split(/(```[\s\S]*?```|~~~[\s\S]*?~~~)/g)
    .map((part, i) =>
      i % 2 === 1
        ? part
        : part
            .split(/(`[^`\n]*`)/g)
            .map((piece, j) => (j % 2 === 1 ? piece : link(piece)))
            .join(''),
    )
    .join('')
}

// The target a rewritten wikilink names.
export function wikilinkTarget(href: string): string | null {
  return href.startsWith(WIKILINK) ? decodeURIComponent(href.slice(WIKILINK.length)) : null
}

// The body without a first line that is a heading of level one saying what the
// page's title already says, which most notes begin with.
export function withoutTitleHeading(body: string, titles: readonly string[]): string {
  const match = /^\s*#[ \t]+(.+?)[ \t]*#*[ \t]*(?:\r?\n|$)/.exec(body)
  if (match === null || !titles.includes((match[1] ?? '').trim())) return body
  return body.slice(match[0].length).replace(/^\s*\n/, '')
}

export interface UpdatedNote {
  path: string
  title: string
  updated: string
}

// The shipped view of the notes updated last, newest first. A vault may write its own in its place.
export const RECENTLY_UPDATED_VIEW = 'Recently_Updated'

// The rows of the view `Recently_Updated`, in its order: each note with its title and the date it
// was updated. A note with no title is titled by its file, and one with no date that reads as one
// is left out.
export function updatedNotes(sections: readonly SearchSection[], limit: number): UpdatedNote[] {
  return sections
    .flatMap((section) => section.rows)
    .flatMap((row) => {
      const title = row.fields['frontmatter.title']
      const updated = row.fields['frontmatter.updated']
      if (typeof updated !== 'string' || Number.isNaN(Date.parse(updated))) return []
      return [
        {
          path: row.path,
          title: typeof title === 'string' && title !== '' ? title : titleOf(row.path),
          updated,
        },
      ]
    })
    .slice(0, limit)
}

// The notes that were updated last, as the view `Recently_Updated` gives them.
export async function recentlyUpdated(transport: Transport, limit: number): Promise<UpdatedNote[]> {
  return updatedNotes(await runView(transport, RECENTLY_UPDATED_VIEW), limit)
}

// The nodes of a code graph, `synapse/<repo>@<branch>/<node>.md`, are written by the
// graph tools, which compute what each holds, and are not changed by hand.
export function isGraphNodePath(path: string): boolean {
  return /^synapse\/[^/]+@[^/]+\//.test(path)
}
