// The files of a set of changes and the diff of the one chosen: the list the Changes sidebar shows,
// in its Changes tab for a session or a run and in its Git tab for a commit. A new file is a row that
// is opened to be read, through `readFile`; a run has every file's content in its patch already.

import { Fragment, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import {
  baseName,
  groupByFolder,
  pathMatches,
  type ChangedFile,
  type ChangeSet,
} from '../domain/changes.ts'
import { imageVersions, type ImageFiles } from '../domain/change-image.ts'
import type { FileTexts, TextFiles } from '../domain/file-texts.ts'
import { openedNote, openedWith, type Opened, type OpenedNote } from '../domain/opened-file.ts'
import { quoteOf, type ReviewComment } from '../domain/review.ts'
import type { FileDiff, PatchLine } from '../domain/unified-diff.ts'
import { useDiffColours } from '../state/useDiffColours.ts'
import type { ChosenFile } from '../state/state.ts'
import { useFileTexts } from '../state/useFileTexts.ts'
import { CodeView } from './CodeView.tsx'
import { diffLineTokens, type LineToken } from './editor/highlight-lines.ts'
import { ImageDiff } from './ImageDiff.tsx'
import { SideBySide } from './SideBySide.tsx'

// A file with more lines than this shows the first of them, so that the page stays quick.
const MOST_LINES = 3000

const LETTERS = { modified: 'M', added: 'A', deleted: 'D', renamed: 'R' } as const

// The lines added and removed, as the rows of a file or a commit show them; none for a binary file.
export function Counts({ added, removed }: { added: number | null; removed: number | null }) {
  if (added === null && removed === null) return <span className="muted small">binary</span>
  return (
    <span className="changes-counts">
      {added !== null && added > 0 && <span className="changes-added">+{added}</span>}
      {removed !== null && removed > 0 && <span className="changes-removed">−{removed}</span>}
    </span>
  )
}

function FileRow({
  file,
  selected,
  onSelect,
}: {
  file: ChangedFile
  selected: boolean
  onSelect: () => void
}) {
  return (
    <button
      className="changes-file"
      aria-current={selected ? 'true' : undefined}
      onClick={onSelect}
      title={file.oldPath === null ? file.path : `${file.oldPath} → ${file.path}`}
    >
      <span className="changes-status" data-status={file.status} aria-label={file.status}>
        {LETTERS[file.status]}
      </span>
      <span className="changes-name">{baseName(file.path)}</span>
      <Counts added={file.added} removed={file.removed} />
    </button>
  )
}

// What a diff can be reviewed with: the comments of the session's review, to mark their lines, and
// how a new one is added. None on a run's page, where nothing can be chosen.
export interface DiffReview {
  // The commit the diff is of, in the Git tab; none in the Changes tab.
  commit: string | null
  comments: readonly ReviewComment[]
  onComment: (comment: Omit<ReviewComment, 'id'>) => void
  // Sends one comment to the agent at once, outside the review; gives back why it could not, else
  // null. None where no harness can take it.
  onSend: ((comment: Omit<ReviewComment, 'id'>) => string | null) | null
}

// Which file's numbers a line is placed by: a removed line has only the old one.
function sideOf(line: PatchLine): 'new' | 'old' {
  return line.kind === 'remove' ? 'old' : 'new'
}

function numberOf(line: PatchLine): number | null {
  return sideOf(line) === 'old' ? line.oldNumber : line.newNumber
}

// The lines chosen in a hunk: from the line first clicked to the one shift-clicked, those on the
// side of the first.
interface Choice {
  hunk: number
  anchor: number
  other: number
}

function chosenLines(lines: readonly PatchLine[], choice: Choice): PatchLine[] {
  const anchor = lines[choice.anchor]
  if (anchor === undefined) return []
  const from = Math.min(choice.anchor, choice.other)
  const to = Math.max(choice.anchor, choice.other)
  return lines
    .slice(from, to + 1)
    .filter((line) => line.kind !== 'note' && sideOf(line) === sideOf(anchor))
}

// The diff with the lines that are shown of it.
function shownOf(diff: FileDiff): FileDiff {
  let room = MOST_LINES
  const hunks = diff.hunks.map((hunk) => {
    const lines = hunk.lines.slice(0, room)
    room -= lines.length
    return { ...hunk, lines }
  })
  return { ...diff, hunks }
}

function lineCount(diff: FileDiff | null): number {
  return (diff?.hunks ?? []).reduce((sum, hunk) => sum + hunk.lines.length, 0)
}

// A line's text with the colours of its language; plain when it has none.
function colouredText(text: string, tokens: readonly LineToken[] | null): ReactNode {
  if (tokens === null) return text
  const parts: ReactNode[] = []
  let at = 0
  for (const { from, to, classes } of tokens) {
    if (from > at) parts.push(text.slice(at, from))
    parts.push(
      <span key={from} className={classes}>
        {text.slice(from, to)}
      </span>,
    )
    at = to
  }
  if (at < text.length) parts.push(text.slice(at))
  return parts
}

function Lines({
  lines,
  colours,
  chosen,
  commented,
  onChoose,
  onOpen,
  after,
  box,
}: {
  lines: PatchLine[]
  colours: ReturnType<typeof useDiffColours>
  chosen: ReadonlySet<PatchLine>
  commented: (line: PatchLine) => boolean
  // A line's number was clicked, with shift or not; none when lines cannot be chosen.
  onChoose: ((index: number, extend: boolean) => void) | null
  // A line was clicked, to open the whole file at it; none when the file cannot be opened.
  onOpen: ((line: PatchLine) => void) | null
  // The row the box goes under: the last chosen line, so that it shows where the person is looking.
  after: number | null
  box: ReactNode
}) {
  return (
    <>
      {lines.map((line, index) => {
        const number = numberOf(line)
        const opens = onOpen !== null && line.kind !== 'note'
        const own = (n: number | null, side: 'new' | 'old') =>
          onChoose !== null && line.kind !== 'note' && n !== null && sideOf(line) === side ? (
            <button
              className="diff-no diff-pick"
              aria-label={`Choose line ${n}`}
              onClick={(event) => onChoose(index, event.shiftKey)}
            >
              {n}
            </button>
          ) : (
            <span className="diff-no">{n ?? ''}</span>
          )
        return (
          <Fragment key={index}>
            <div
              className="diff-row"
              data-kind={line.kind}
              data-chosen={chosen.has(line) || undefined}
              data-commented={(number !== null && commented(line)) || undefined}
              data-opens={opens || undefined}
              onClick={
                opens
                  ? (event) => {
                      // A line's number chooses it, and dragging over text selects it.
                      if ((event.target as Element).closest('button') !== null) return
                      if (window.getSelection()?.isCollapsed === false) return
                      onOpen(line)
                    }
                  : undefined
              }
            >
              {own(line.oldNumber, 'old')}
              {own(line.newNumber, 'new')}
              <span className="diff-sign">
                {line.kind === 'add' ? '+' : line.kind === 'remove' ? '−' : ''}
              </span>
              <span className="diff-text">
                {colouredText(line.text, diffLineTokens(line, colours))}
              </span>
            </div>
            {after === index && box}
          </Fragment>
        )
      })}
    </>
  )
}

// Under the chosen lines: what they are, and the comment on them, written at once: saved to the
// review, or sent to the agent on its own. The draft is kept by the diff, so that extending the
// choice, which moves the box, does not lose it.
function CommentBox({
  label,
  text,
  onText,
  onSave,
  onSend,
  onCancel,
}: {
  label: string
  text: string
  onText: (text: string) => void
  onSave: (text: string) => void
  // Gives back why the comment could not be sent, else null.
  onSend: ((text: string) => string | null) | null
  onCancel: () => void
}) {
  const own = useRef<HTMLDivElement>(null)
  const [problem, setProblem] = useState<string | null>(null)
  // It shows under the chosen lines; brought into view in case they are at the bottom.
  useEffect(() => {
    own.current?.scrollIntoView({ block: 'nearest' })
  }, [])
  const save = () => {
    if (text.trim() !== '') onSave(text.trim())
  }
  const send = () => {
    if (text.trim() !== '' && onSend !== null) setProblem(onSend(text.trim()))
  }
  return (
    <div ref={own} className="diff-comment" role="group" aria-label="Comment on the chosen lines">
      <span className="muted small">{label}</span>
      <textarea
        className="diff-comment-text"
        aria-label="Comment"
        value={text}
        autoFocus
        rows={3}
        onChange={(event) => onText(event.target.value)}
        onKeyDown={(event) => {
          if (event.key === 'Escape') onCancel()
          else if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
            event.preventDefault()
            if (event.shiftKey && onSend !== null) send()
            else save()
          }
        }}
      />
      <span className="diff-comment-actions">
        <button className="primary small" disabled={text.trim() === ''} onClick={save}>
          Save
        </button>
        {onSend !== null && (
          <button
            className="secondary small"
            title="Send only this comment to the agent (Cmd or Ctrl+Shift+Enter)"
            disabled={text.trim() === ''}
            onClick={send}
          >
            Send now
          </button>
        )}
        <button className="secondary small" onClick={onCancel}>
          Cancel
        </button>
      </span>
      {problem !== null && (
        <p className="muted small" role="status">
          {problem}
        </p>
      )}
    </div>
  )
}

// What is open over the window: the versions and their repository as they were when it was opened,
// and the line it was opened at. It is kept outside the lists of changes, so that reading them again
// neither changes the text under the reader nor closes it.
export interface OpenedTexts {
  texts: FileTexts
  repository: { name: string; folder: string }
  line: { old: number | null; new: number | null } | null
}

// An opened file in a window: both versions side by side, or the one there is.
export function OpenedView({
  opened: { texts, repository, line },
  onClose,
}: {
  opened: OpenedTexts
  onClose: () => void
}) {
  if (texts.old !== null && texts.new !== null) {
    return (
      <SideBySide
        old={texts.old}
        new={texts.new}
        repository={repository}
        line={line}
        onClose={onClose}
      />
    )
  }
  const only = texts.new ?? texts.old
  if (only === null) return null
  const added = texts.new !== null
  return (
    <CodeView
      path={only.path}
      repository={repository}
      text={only.text}
      line={(added ? line?.new : line?.old) ?? null}
      note={added ? 'Added file' : 'Deleted file'}
      onClose={onClose}
    />
  )
}

function DiffView({
  file,
  diff,
  note,
  onReadAgain,
  review,
  imageFiles,
  textFiles,
  onOpenTexts,
  scope,
  readOn,
}: {
  file: ChangedFile
  diff: FileDiff | null
  // What is said of a new file whose diff is not there; none for any other file.
  note: OpenedNote | null
  // Reads the new file once more.
  onReadAgain: () => void
  review: DiffReview | null
  imageFiles: ImageFiles | null
  textFiles: TextFiles | null
  onOpenTexts: (opened: OpenedTexts) => void
  scope: string
  readOn: ChangeSet
}) {
  const images = imageFiles === null ? null : imageVersions(file)
  const [choice, setChoice] = useState<Choice | null>(null)
  // The comment being written on the chosen lines; a new choice starts it again, extending keeps it.
  const [draft, setDraft] = useState('')
  const key = useMemo(
    () =>
      [
        scope,
        file.path,
        ...(diff?.hunks ?? []).flatMap((hunk) => [
          hunk.header,
          ...hunk.lines.map((line) => `${line.kind} ${line.text}`),
        ]),
      ].join('\n'),
    [scope, file.path, diff],
  )
  const texts = useFileTexts(textFiles, file, diff, key)
  const shown = useMemo(() => (diff === null ? null : shownOf(diff)), [diff])
  const cut = lineCount(diff) - lineCount(shown)
  const colours = useDiffColours(texts, shown)
  const open =
    texts === null || textFiles === null
      ? null
      : (line: OpenedTexts['line']) =>
          onOpenTexts({
            texts,
            repository: { name: textFiles.repository, folder: textFiles.folder },
            line,
          })
  const clear = () => {
    setChoice(null)
    setDraft('')
  }
  const mine = (review?.comments ?? []).filter(
    (c) => c.path === file.path && c.commit === (review?.commit ?? null),
  )
  const commented = (line: PatchLine) => {
    const n = numberOf(line)
    return n !== null && mine.some((c) => c.side === sideOf(line) && n >= c.start && n <= c.end)
  }
  return (
    <section className="changes-diff" aria-label={`Changes in ${file.path}`}>
      <div className="changes-diff-title">
        <h3 className="mono">
          {file.oldPath !== null && <span className="muted">{file.oldPath} → </span>}
          {file.path}
        </h3>
        {texts !== null && open !== null && (
          <button className="secondary small" onClick={() => open(null)}>
            {texts.old !== null && texts.new !== null ? 'Open side by side' : 'Open file'}
          </button>
        )}
      </div>
      {images !== null && imageFiles !== null && (
        <ImageDiff
          // Pictures of a file of the same name in another list are not this one's.
          key={scope}
          file={file.path}
          versions={images}
          files={imageFiles}
          readOn={readOn}
        />
      )}
      {file.binary && images === null && (
        <p className="muted small">A binary file: there are no lines to show.</p>
      )}
      {!file.binary && note !== null && (
        <p className="muted small" role={note.failed ? 'alert' : undefined}>
          {note.text}
          {note.failed && (
            <>
              {' '}
              <button className="secondary small" onClick={onReadAgain}>
                Try again
              </button>
            </>
          )}
        </p>
      )}
      {diff?.notKept === true && (
        <p className="muted small">
          The content of this file was not kept: it was larger than the limit a run keeps.
        </p>
      )}
      {diff !== null && !file.binary && !diff.notKept && diff.hunks.length === 0 && (
        <p className="muted small">No lines changed.</p>
      )}
      {shown !== null && shown.hunks.length > 0 && (
        <div className="diff-hunks">
          {shown.hunks.map(({ header, lines }, index) => {
            const here = choice !== null && choice.hunk === index
            const chosen = here ? chosenLines(lines, choice) : []
            const first = chosen[0]
            const last = chosen.at(-1)
            const start = first === undefined ? null : numberOf(first)
            const end = last === undefined ? null : numberOf(last)
            const onSend = review?.onSend ?? null
            const place =
              first === undefined || start === null || end === null
                ? null
                : { path: file.path, side: sideOf(first), start, end, ...quoteOf(chosen) }
            const box =
              review !== null && place !== null ? (
                <CommentBox
                  key={`${index}-${start}-${end}`}
                  label={`${chosen.length === 1 ? 'Line' : 'Lines'} ${start === end ? start : `${start}–${end}`}${place.side === 'old' ? ' (removed)' : ''} chosen`}
                  text={draft}
                  onText={setDraft}
                  onCancel={clear}
                  onSave={(text) => {
                    review.onComment({ ...place, commit: review.commit, text })
                    clear()
                  }}
                  onSend={
                    onSend === null
                      ? null
                      : (text) => {
                          const problem = onSend({ ...place, commit: review.commit, text })
                          if (problem === null) clear()
                          return problem
                        }
                  }
                />
              ) : null
            return (
              <div key={index} className="diff-hunk">
                <div className="diff-header mono">{header}</div>
                <Lines
                  lines={lines}
                  colours={colours}
                  chosen={new Set(chosen)}
                  commented={commented}
                  onChoose={
                    review === null
                      ? null
                      : (line, extend) => {
                          if (extend && here) {
                            setChoice({ ...choice, other: line })
                          } else {
                            setChoice({ hunk: index, anchor: line, other: line })
                            setDraft('')
                          }
                        }
                  }
                  onOpen={
                    open === null
                      ? null
                      : ({ oldNumber, newNumber }) => open({ old: oldNumber, new: newNumber })
                  }
                  after={here && box !== null ? Math.max(choice.anchor, choice.other) : null}
                  box={box}
                />
              </div>
            )
          })}
        </div>
      )}
      {cut > 0 && <p className="muted small">{cut} more lines are not shown.</p>}
    </section>
  )
}

// What is shut in the sidebar's lists, by name. It is kept outside the lists, so that it stays when
// they are taken off the screen.
export interface Shut {
  items: readonly string[]
  onToggle: (item: string) => void
}

// The file chosen in each list, by the list's scope. Kept outside the lists, as `Shut` is, so that a
// choice stays when the list is taken off the screen and shown again.
export interface Chosen {
  files: Readonly<Record<string, ChosenFile>>
  onChoose: (scope: string, choice: ChosenFile) => void
}

// The changed files of one set, grouped by folder, with the diff of the one chosen.
export function FileChanges({
  set,
  focusFile,
  resetKey,
  readFile,
  shut,
  chosen,
  scope,
  review = null,
  imageFiles = null,
  texts = null,
  onOpenTexts,
}: {
  set: ChangeSet
  // The file an activity asked for, by the whole path it names it with.
  focusFile: string | null
  // The row the person chose counts while this stays the same: it changes when what is shown does.
  resetKey: string
  // Reads a new file's whole patch when its row is chosen; null when the set has every file's.
  readFile: ((path: string) => Promise<FileDiff | null>) | null
  shut: Shut
  chosen: Chosen
  // Tells this list's folders from those of the same name in another list.
  scope: string
  // How the diff is commented on; none where it cannot be.
  review?: DiffReview | null
  // The versions of a changed image, which then shows as pictures; none where it does not.
  imageFiles?: ImageFiles | null
  // Where the whole versions of a changed file are read; none where they cannot be.
  texts?: TextFiles | null
  // The versions of a file are to be opened over the window.
  onOpenTexts: (opened: OpenedTexts) => void
}) {
  const selection = chosen.files[scope] ?? null
  const [opened, setOpened] = useState<Opened | null>(null)
  const [tries, setTries] = useState(0)

  const files = set.files
  // A file that is new is read when it is chosen; the first of the others is shown at once.
  const picked = selection?.key === resetKey ? selection.path : null
  const named =
    focusFile === null ? null : (files.find((f) => pathMatches(focusFile, f.path))?.path ?? null)
  const current =
    files.find((f) => f.path === (picked ?? named)) ??
    files.find((f) => f.status !== 'added') ??
    null
  const currentPath = current?.path
  const mustRead =
    current !== null && current.deferred && readFile !== null && !set.diffs.has(current.path)

  // A new file's content is asked for when its row is chosen, and again as the changes are.
  useEffect(() => {
    if (readFile === null || currentPath === undefined || !mustRead) return
    let live = true
    readFile(currentPath)
      .then((diff) => {
        if (live) setOpened(openedWith(currentPath, diff))
      })
      .catch((error: unknown) => {
        if (!live) return
        const message = error instanceof Error ? error.message : String(error)
        setOpened({ path: currentPath, status: 'failed', message })
      })
    return () => {
      live = false
    }
  }, [set, readFile, currentPath, mustRead, tries])

  const added = files.reduce((sum, f) => sum + (f.added ?? 0), 0)
  const removed = files.reduce((sum, f) => sum + (f.removed ?? 0), 0)
  const diff =
    current === null
      ? null
      : (set.diffs.get(current.path) ??
        (mustRead && opened?.path === current.path && opened.status === 'read'
          ? opened.diff
          : null))

  return (
    <>
      <p className="changes-summary muted small">
        {files.length} {files.length === 1 ? 'file' : 'files'} changed{' '}
        <span className="changes-added">+{added}</span>{' '}
        <span className="changes-removed">−{removed}</span>
      </p>
      <div className="changes-list" role="group" aria-label="Changed files">
        {groupByFolder(files).map((folder) => {
          const item = `${scope}\n${folder.folder}`
          const closed = shut.items.includes(item)
          return (
            <div key={folder.folder} className="changes-group">
              {folder.folder !== '' && (
                <button
                  className="changes-folder mono muted small"
                  aria-expanded={!closed}
                  onClick={() => shut.onToggle(item)}
                >
                  <span aria-hidden="true">{closed ? '▸' : '▾'}</span> {folder.folder}/
                </button>
              )}
              {!closed &&
                folder.files.map((file) => (
                  <FileRow
                    key={file.path}
                    file={file}
                    selected={file.path === current?.path}
                    onSelect={() => chosen.onChoose(scope, { key: resetKey, path: file.path })}
                  />
                ))}
            </div>
          )
        })}
      </div>
      {current !== null && (
        <DiffView
          key={current.path}
          file={current}
          diff={diff}
          note={mustRead ? openedNote(opened, current.path) : null}
          onReadAgain={() => {
            setOpened(null)
            setTries((n) => n + 1)
          }}
          review={review}
          imageFiles={imageFiles}
          textFiles={texts}
          onOpenTexts={onOpenTexts}
          scope={scope}
          readOn={set}
        />
      )}
    </>
  )
}
