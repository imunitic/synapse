// The Activity tab of the Changes sidebar, for a terminal session: what the harness in it was told
// and did, read from the session file it writes as it grows, every tool call with its result in
// full, and chosen by kind of action. It stays at the bottom while new actions come, unless the
// person has scrolled up.

import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { ActivityBody, KindChips, type RowMarks } from '../components/ActivityView.tsx'
import { SearchBox } from '../components/SearchBox.tsx'
import {
  findMatches,
  matchKey,
  opensActivitySearch,
  shownActions,
  type Match,
} from '../domain/activity-search.ts'
import { matchSummary } from '../domain/search.ts'
import { readSessionLog, samePath, type ActionKind } from '../domain/activity.ts'
import { conversationsOf, loadEarlier, onConversationsChange } from '../state/conversations.ts'
import { baseName } from '../domain/changes.ts'

// The Activity tab of a terminal session: what each conversation followed in it has done.
export function ActivityTab({
  session,
  kinds,
  onKinds,
  file,
  onFile,
  within,
}: {
  // Whether a key press is the person's in the sidebar.
  within: (key: Event) => boolean
  session: string
  // The kinds of action shown; none is all.
  kinds: readonly ActionKind[]
  onKinds: (kinds: ActionKind[]) => void
  // The file whose actions alone are shown, and choosing one or none.
  file: string | null
  onFile: (file: string | null) => void
}) {
  const [, setTick] = useState(0)
  useEffect(() => onConversationsChange(() => setTick((n) => n + 1)), [])
  const followed = conversationsOf(session)
  const [chosen, setChosen] = useState<string | null>(null)
  const [expanded, setExpanded] = useState(false)
  const body = useRef<HTMLDivElement>(null)
  // Whether the person is at the bottom, which is where new actions show.
  const atBottom = useRef(true)
  const current = followed.find((f) => f.id === chosen) ?? followed.at(-1)
  const activity = useMemo(
    () =>
      current === undefined ? null : readSessionLog(current.harness, current.lines.join('\n')),
    // Every change to the lines makes a new list, which is what says they are not the ones
    // that were read.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [current?.id, current?.lines],
  )
  const shown = useMemo(() => new Set(kinds), [kinds])

  // Earlier lines go above what is read: the distance from the bottom stays as it was.
  const fromBottom = useRef<number | null>(null)
  useLayoutEffect(() => {
    const element = body.current
    if (element === null || fromBottom.current === null) return
    element.scrollTop = element.scrollHeight - fromBottom.current
    fromBottom.current = null
  }, [current?.lines])

  // The search, while it is open: how often it has been asked for, the word, the match chosen and
  // how often the person has moved to one.
  const [search, setSearch] = useState<{
    asked: number
    query: string
    chosen: string | null
    moved: number
  } | null>(null)
  const searching = search !== null
  const rows = useMemo(
    () => (activity === null ? null : shownActions(activity, shown, file)),
    [activity, shown, file],
  )
  const query = search?.query ?? ''
  const found = useMemo(
    () => (rows === null ? [] : findMatches(rows.actions, rows.folder, query)),
    [rows, query],
  )
  // The match chosen, or the newest when none is or it shows no more.
  const at = found.findIndex((m) => matchKey(m) === search?.chosen)
  const index = at === -1 ? found.length - 1 : at
  const shownMatch = found[index]
  const active = shownMatch === undefined ? null : matchKey(shownMatch)
  const marks = useMemo(() => {
    const byRow = new Map<number, RowMarks & { matches: Match[] }>()
    for (const match of found) {
      const row = byRow.get(match.row) ?? { matches: [], active: null }
      row.matches.push(match)
      if (matchKey(match) === active) row.active = active
      byRow.set(match.row, row)
    }
    return byRow
  }, [found, active])

  // To the match `by` places on, round from either end.
  const move = (by: number) => {
    const next = found[(index + by + found.length) % found.length]
    if (next === undefined) return
    setSearch((s) => s && { ...s, chosen: matchKey(next), moved: s.moved + 1 })
  }

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (!opensActivitySearch(event, navigator.platform) || !within(event)) return
      // The terminal may still hold the focus, and has a search of its own on the same keys.
      event.preventDefault()
      event.stopPropagation()
      setSearch((s) =>
        s === null ? { asked: 1, query: '', chosen: null, moved: 0 } : { ...s, asked: s.asked + 1 },
      )
    }
    window.addEventListener('keydown', onKey, true)
    return () => window.removeEventListener('keydown', onKey, true)
  }, [within])

  // The row of the match shown is opened, and the match brought into view.
  useEffect(() => {
    const mark = body.current?.querySelector('[data-search-active]')
    if (mark === null || mark === undefined) return
    const row = mark.closest('details')
    // A match in the head of a row is in view without opening it.
    if (row !== null && mark.closest('summary') === null) row.open = true
    mark.scrollIntoView({ block: 'center' })
  }, [active, search?.moved, expanded])

  useEffect(() => {
    const element = body.current
    if (element !== null && atBottom.current && !searching) {
      element.scrollTop = element.scrollHeight
    }
  }, [activity, expanded, shown, searching])

  if (current === undefined || activity === null) {
    return <p className="panel-empty">No harness conversation is followed in this session.</p>
  }
  return (
    <>
      <div className="activity-tab-head">
        {followed.length > 1 &&
          followed.map((f, i) => (
            <button
              key={f.id}
              className="chip"
              aria-pressed={f.id === current.id}
              onClick={() => setChosen(f.id)}
            >
              {f.harness} {i + 1}
            </button>
          ))}
        {file !== null && (
          <button
            className="chip chip-button"
            aria-label={`Show every file, not only ${baseName(file)}`}
            title={file}
            onClick={() => onFile(null)}
          >
            {baseName(file)} only ✕
          </button>
        )}
        <KindChips
          actions={activity.actions}
          kinds={shown}
          onKinds={(next) => onKinds([...next])}
        />
        <span className="activity-tab-actions">
          <button className="link" aria-pressed={expanded} onClick={() => setExpanded(!expanded)}>
            {expanded ? 'Collapse all' : 'Expand all'}
          </button>
        </span>
      </div>
      {search !== null && (
        <div className="activity-search">
          <SearchBox
            label="Search the activity"
            query={search.query}
            said={matchSummary(search.query, index, found.length)}
            asked={search.asked}
            opens={opensActivitySearch}
            onQuery={(text) => {
              // A new word starts at its newest match.
              const newest = rows && findMatches(rows.actions, rows.folder, text).at(-1)
              setSearch(
                (s) =>
                  s && {
                    ...s,
                    query: text,
                    chosen: newest ? matchKey(newest) : null,
                    moved: s.moved + 1,
                  },
              )
            }}
            onOlder={() => move(-1)}
            onNewer={() => move(1)}
            onClose={() => setSearch(null)}
          />
        </div>
      )}
      <div
        ref={body}
        className="activity-tab-body"
        aria-label="Activity"
        onScroll={(event) => {
          const e = event.currentTarget
          atBottom.current = e.scrollHeight - e.scrollTop - e.clientHeight < 24
        }}
      >
        {current.earlier === true && (
          <button
            className="link activity-earlier"
            onClick={() => {
              const element = body.current
              if (element !== null) fromBottom.current = element.scrollHeight - element.scrollTop
              loadEarlier(session, current.id)
            }}
          >
            Load earlier
          </button>
        )}
        <ActivityBody
          activity={activity}
          expanded={expanded}
          kinds={shown}
          marks={marks}
          file={file}
          onFile={(path) => onFile(file !== null && samePath(file, path) ? null : path)}
          empty={`Nothing has been said in this ${current.harness} session yet.`}
        />
      </div>
    </>
  )
}
