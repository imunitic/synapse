// The search of an Activity list: the text each row shows, and where a word is in it.

import { actionsOnFile, commonFolder, shownCommand, shownPath } from './activity.ts'
import type { Action, ActionKind, Activity } from './activity.ts'
import { SEARCH_LIMIT, type SearchKey } from './search.ts'

// The most of what came of an action that a row shows.
const MAX_DETAIL = 20_000

// The actions of an activity that show, with only the kinds chosen, none being all, and only those
// of one file when one is chosen; and the folder their paths are shown without.
export function shownActions(
  activity: Activity,
  kinds: ReadonlySet<ActionKind> | null,
  file: string | null,
): { actions: readonly Action[]; folder: string } {
  const { actions: all, changes } = activity
  const ofFile = file === null ? all : actionsOnFile(all, file)
  const actions =
    kinds === null || kinds.size === 0 ? ofFile : ofFile.filter((a) => kinds.has(a.kind))
  const folder = commonFolder([
    ...changes.map((c) => c.path),
    ...actions
      .filter((a) => a.kind === 'read' || a.kind === 'write' || a.kind === 'edit')
      .flatMap((a) => (a.target === null ? [] : [a.target])),
  ])
  return { actions, folder }
}

// The part of an activity row that a search looks in.
export type RowPart = 'title' | 'target' | 'detail'

// What a row shows of an action's parts; '' for a part it does not have.
export function rowTexts(action: Action, folder: string): Record<RowPart, string> {
  const target = action.target ?? ''
  const detail = action.detail ?? ''
  return {
    title: action.title,
    target:
      action.kind === 'command'
        ? shownCommand(target, folder)
        : action.kind === 'search'
          ? target
          : shownPath(target, folder),
    detail: detail.length > MAX_DETAIL ? `${detail.slice(0, MAX_DETAIL)}\n…` : detail,
  }
}

// One place where the searched text occurs.
export interface Match {
  // The row's place among those shown.
  row: number
  part: RowPart
  // Where in that part's text, and how long.
  start: number
  length: number
}

// What tells one match from another while the same rows show.
export function matchKey(match: Match): string {
  return `${match.row}:${match.part}:${match.start}`
}

// Where `query` is in the rows, whatever its case, from the first row to the last. Past
// SEARCH_LIMIT the newest are kept.
export function findMatches(actions: readonly Action[], folder: string, query: string): Match[] {
  if (query === '') return []
  const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu')
  const found: Match[] = []
  // From the last row back, so that no more is looked at than is kept.
  for (let row = actions.length - 1; row >= 0 && found.length < SEARCH_LIMIT; row--) {
    const texts = rowTexts(actions[row]!, folder)
    const here: Match[] = []
    for (const part of ['title', 'target', 'detail'] as const) {
      for (const hit of texts[part].matchAll(pattern)) {
        here.push({ row, part, start: hit.index, length: hit[0].length })
      }
    }
    found.unshift(...here.slice(-(SEARCH_LIMIT - found.length)))
  }
  return found
}

// A piece of a text, and the match it is, if it is one.
export interface Segment {
  text: string
  match: Match | null
}

// `text`, which starts at `from` of the part the matches are in, cut where they begin and end.
export function segments(text: string, matches: readonly Match[], from = 0): Segment[] {
  const cut: Segment[] = []
  let done = 0
  for (const match of matches) {
    const start = Math.max(match.start - from, done)
    const end = Math.min(match.start - from + match.length, text.length)
    if (end <= start) continue
    if (start > done) cut.push({ text: text.slice(done, start), match: null })
    cut.push({ text: text.slice(start, end), match })
    done = end
  }
  if (done < text.length) cut.push({ text: text.slice(done), match: null })
  return cut
}

// Whether a key opens the search of the Activity tab: Cmd+F on macOS and Ctrl+F elsewhere.
export function opensActivitySearch(key: SearchKey, platform: string): boolean {
  if (key.key.toLowerCase() !== 'f' || key.altKey || key.shiftKey) return false
  return platform.startsWith('Mac') ? key.metaKey && !key.ctrlKey : key.ctrlKey && !key.metaKey
}
