// Showing what an agent did: the files it changed, its actions and the search over them.

import { useCallback, useState } from 'react'
import {
  matchKey,
  rowTexts,
  segments,
  shownActions,
  type Match,
} from '../domain/activity-search.ts'
import {
  readActivity,
  shownPath,
  type Action,
  type Activity,
  type SessionStats,
  KIND_NAMES,
  kindCounts,
  type ActionKind,
  type FileChange,
  samePath,
} from '../domain/activity.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from '../state/useLoad.ts'

const KIND_LABEL: Record<Action['kind'], string> = {
  read: 'read',
  write: 'new file',
  edit: 'edit',
  command: 'run',
  search: 'search',
  message: 'said',
  prompt: 'you',
  thinking: 'thought',
  other: 'tool',
  error: 'error',
}

function statsText(harness: Activity['harness'], stats: SessionStats): string {
  const parts: string[] = [harness]
  if (stats.turns !== null) parts.push(`${stats.turns} turns`)
  if (stats.durationMs !== null) parts.push(`${(stats.durationMs / 1000).toFixed(1)} s`)
  if (stats.costUsd !== null && stats.costUsd > 0)
    parts.push(`$${stats.costUsd.toFixed(stats.costUsd < 0.01 ? 4 : 2)}`)
  if (stats.inputTokens !== null || stats.outputTokens !== null) {
    parts.push(`${stats.inputTokens ?? 0} in / ${stats.outputTokens ?? 0} out tokens`)
  }
  return parts.join(' · ')
}

// The matches of a search in one row, and the one shown, when it is in that row.
export interface RowMarks {
  matches: readonly Match[]
  active: string | null
}

const NO_MATCHES: readonly Match[] = []

// A piece of a row's text, with the matches of a search marked in it. `from` is where the piece
// starts in its part.
function Marked({
  text,
  matches,
  active,
  from = 0,
}: {
  text: string
  matches: readonly Match[]
  active: string | null
  from?: number
}) {
  if (matches.length === 0) return text
  return segments(text, matches, from).map((piece, i) =>
    piece.match === null ? (
      piece.text
    ) : (
      <mark
        key={i}
        className="search-mark"
        data-search-active={matchKey(piece.match) === active ? true : undefined}
      >
        {piece.text}
      </mark>
    ),
  )
}

// What came of an action. A change to a file has its added and removed lines
// colored.
function Detail({ action, text, marks }: { action: Action; text: string; marks: RowMarks | null }) {
  const matches = marks?.matches.filter((m) => m.part === 'detail') ?? NO_MATCHES
  const active = marks?.active ?? null
  const isDiff = action.kind === 'edit' || action.kind === 'write'
  // Where the line being drawn starts in the text.
  let from = 0
  return (
    <pre className="activity-detail mono">
      {isDiff ? (
        text.split('\n').map((line, i) => {
          const at = from
          from += line.length + 1
          return (
            <span
              key={i}
              className="diff-line"
              data-change={line.startsWith('+') ? 'add' : line.startsWith('-') ? 'del' : undefined}
            >
              <Marked text={line} matches={matches} active={active} from={at} />
              {'\n'}
            </span>
          )
        })
      ) : (
        <Marked text={text} matches={matches} active={active} />
      )}
    </pre>
  )
}

function ActionRow({
  action,
  folder,
  expanded = false,
  marks = null,
}: {
  action: Action
  folder: string
  // Every row open, whatever it is by default.
  expanded?: boolean
  marks?: RowMarks | null
}) {
  const texts = rowTexts(action, folder)
  const marked = (part: 'title' | 'target') => (
    <Marked
      text={texts[part]}
      matches={marks?.matches.filter((m) => m.part === part) ?? NO_MATCHES}
      active={marks?.active ?? null}
    />
  )
  const head = (
    <>
      <span className="activity-kind" data-kind={action.kind}>
        {KIND_LABEL[action.kind]}
      </span>
      <span>{marked('title')}</span>
      {action.target !== null && (
        <span className="mono activity-target" title={action.target}>
          {marked('target')}
        </span>
      )}
      {action.status !== 'ok' && action.kind !== 'error' && (
        <span className="activity-status" data-status={action.status}>
          {action.status}
        </span>
      )}
    </>
  )
  // A command row always opens, to the whole command: its one line may be cut, or may leave out a
  // first `cd`.
  const command = action.kind === 'command' ? action.target : null
  const hasDetail = action.detail !== null && action.detail !== ''
  if (command === null && !hasDetail) {
    return <div className="activity-row">{head}</div>
  }
  return (
    // The key makes a change of `expanded` apply to rows that were opened or closed by hand.
    <details
      key={String(expanded)}
      className="activity-row"
      open={
        expanded ||
        action.kind === 'message' ||
        action.kind === 'prompt' ||
        action.status === 'failed'
      }
    >
      <summary>{head}</summary>
      {command !== null && <pre className="activity-detail activity-command mono">{command}</pre>}
      {hasDetail && <Detail action={action} text={texts.detail} marks={marks} />}
    </details>
  )
}

// The files an activity changed and its actions: what a session did, or what a
// conversation has done so far.
// A toggle chip for each kind of action there is, with how many; several can be on, and none on is
// every kind. Kept apart from the list, so that it can stay in view while the list scrolls.
export function KindChips({
  actions,
  kinds,
  onKinds,
}: {
  actions: readonly Action[]
  kinds: ReadonlySet<ActionKind>
  onKinds: (kinds: ReadonlySet<ActionKind>) => void
}) {
  if (actions.length === 0) return null
  return (
    <div className="chips activity-kinds" role="group" aria-label="Kinds of action shown">
      {kindCounts(actions).map(({ kind, count }) => {
        const on = kinds.has(kind)
        return (
          <button
            key={kind}
            className="chip chip-button"
            aria-pressed={on}
            onClick={() => {
              const next = new Set(kinds)
              if (on) next.delete(kind)
              else next.add(kind)
              onKinds(next)
            }}
          >
            {KIND_NAMES[kind]} {count}
          </button>
        )
      })}
    </div>
  )
}

// Up to this many files changed are listed at once; more start folded, behind how many there are.
const FILES_OPEN = 3

const MARKS: Record<FileChange['change'], string> = { add: '+', update: '~', delete: '−' }

// The files the conversation changed: one line each, its name and then its folder, cut short to fit,
// with the whole path when pointed at. A file is a button: it shows its diff where there is one, or,
// where files can be chosen, it chooses that file.
function ChangedFiles({
  changes,
  folder,
  onShowChange,
  file,
  onFile,
}: {
  changes: readonly FileChange[]
  folder: string
  onShowChange?: (path: string) => void
  // The file whose actions alone are shown, and choosing one: given, a file's name chooses it, and
  // is its only action.
  file: string | null
  onFile?: (path: string) => void
}) {
  const [open, setOpen] = useState(changes.length <= FILES_OPEN)
  return (
    <section className="activity-files" aria-label="Files changed">
      <button className="link small" aria-expanded={open} onClick={() => setOpen(!open)}>
        {open ? '▾' : '▸'} {changes.length} {changes.length === 1 ? 'file' : 'files'} changed
      </button>
      {open && (
        <div className="activity-files-list">
          {changes.map((c) => {
            const shown = shownPath(c.path, folder)
            const cut = shown.lastIndexOf('/')
            const content = (
              <>
                <span className="activity-file-mark">{MARKS[c.change]} </span>
                <span className="activity-file-name">
                  {cut === -1 ? shown : shown.slice(cut + 1)}
                </span>
                {cut !== -1 && <span className="activity-file-folder"> {shown.slice(0, cut)}</span>}
              </>
            )
            if (onFile !== undefined) {
              return (
                <span key={c.path} className="activity-file-row">
                  <button
                    className="activity-file mono small"
                    aria-pressed={file !== null && samePath(file, c.path)}
                    title={`Show what this conversation did to ${c.path}`}
                    onClick={() => onFile(c.path)}
                  >
                    {content}
                  </button>
                </span>
              )
            }
            return onShowChange === undefined ? (
              <span key={c.path} className="activity-file mono small" title={c.path}>
                {content}
              </span>
            ) : (
              <button
                key={c.path}
                className="activity-file mono small"
                title={`Show what changed in ${c.path}`}
                onClick={() => onShowChange(c.path)}
              >
                {content}
              </button>
            )
          })}
        </div>
      )}
    </section>
  )
}

// The changed files and the actions of one activity, of the kinds and the file chosen.
export function ActivityBody({
  activity,
  empty,
  expanded = false,
  onShowChange,
  kinds = null,
  file = null,
  onFile,
  marks = null,
}: {
  activity: Activity
  // Said when there is nothing in it.
  empty: string
  expanded?: boolean
  // A file that was changed is a button, which shows its diff where there is one: given the whole
  // path the activity names it by.
  onShowChange?: (path: string) => void
  // The kinds of action shown; none, or an empty set, shows every action.
  kinds?: ReadonlySet<ActionKind> | null
  // One file whose actions alone are shown, opened; and choosing one by its name in the files.
  file?: string | null
  onFile?: (path: string) => void
  // The matches of a search of the rows shown, by the row they are in.
  marks?: ReadonlyMap<number, RowMarks> | null
}) {
  const { actions: all, changes } = activity
  const { actions, folder } = shownActions(activity, kinds, file)
  return (
    <>
      {changes.length > 0 && (
        <ChangedFiles
          changes={changes}
          folder={folder}
          onShowChange={onShowChange}
          file={file}
          {...(onFile === undefined ? {} : { onFile })}
        />
      )}
      {actions.length === 0 ? (
        <p className="muted small">{all.length === 0 ? empty : 'No action of the kinds chosen.'}</p>
      ) : (
        <div className="activity-list">
          {actions.map((action, i) => (
            <ActionRow
              key={i}
              action={action}
              folder={folder}
              expanded={expanded || file !== null}
              marks={marks?.get(i) ?? null}
            />
          ))}
        </div>
      )}
    </>
  )
}

// What the agent did in one session: the files it changed, its commands and
// what it said.
export function ActivityView({
  path,
  onShowChange,
}: {
  path: string
  onShowChange?: (path: string) => void
}) {
  const load = useCallback(() => transport.readText(path).then(readActivity), [path])
  const { state } = useLoad(load)
  if (state.status === 'loading') return <p className="muted small">Loading the session…</p>
  if (state.status === 'failed') {
    return <p className="muted small">The transcript could not be read: {state.error}</p>
  }
  const { harness, stats } = state.data
  return (
    <div className="activity">
      <p className="muted small">{statsText(harness, stats)}</p>
      <ActivityBody
        activity={state.data}
        onShowChange={onShowChange}
        empty={
          harness === 'unknown'
            ? 'This transcript is in a form the app does not know.'
            : 'The transcript records no actions, only how the session ended.'
        }
      />
    </div>
  )
}
