// The two versions of a changed file over the whole window, to read and copy from: next to each
// other in two panes that are aligned and scroll as one, or unified in one pane, the removed lines
// above what took their place. Stretches that did not change are folded.

import { defaultKeymap } from '@codemirror/commands'
import { bracketMatching } from '@codemirror/language'
import { getChunks, MergeView, uncollapseUnchanged, unifiedMergeView } from '@codemirror/merge'
import type { Chunk } from '@codemirror/merge'
import { Compartment, EditorState } from '@codemirror/state'
import type { Extension } from '@codemirror/state'
import { EditorView, keymap, lineNumbers } from '@codemirror/view'
import { useEffect, useId, useRef, useState } from 'react'
import type { TextVersion } from '../domain/file-texts.ts'
import { rememberVersionsView, versionsView, type VersionsView } from '../domain/versions-view.ts'
import { languageOfPath, loadedLanguage, loadLanguage } from './editor/languages.ts'
import { lineStart, markedLine } from './editor/marked-line.ts'
import { editorTheme, fillingHeight } from './editor/synapse-language.ts'
import { WindowDialog } from './WindowDialog.tsx'

const FOLDING = { margin: 3, minSize: 4 }

interface Fold {
  from: number
  to: number
}

// What is on the screen, in either view.
interface Shown {
  // The pane of the new version, whose lines say what place is shown.
  pane: EditorView
  // Every pane. Each has the same folds, in the same order.
  panes: readonly EditorView[]
  // What scrolls.
  scroller: HTMLElement
  destroy: () => void
}

// Where the reader is, in places of the new version, to show the other view at the same place.
interface Place {
  // The line at the middle; null when the text ends above it.
  middle: number | null
  // Where each stretch starts that is still folded.
  folded: readonly number[]
}

// The stretches a pane has folded, in their order.
function foldsOf(view: EditorView): Fold[] {
  const folds: Fold[] = []
  for (const decorations of view.state.facet(EditorView.decorations)) {
    if (typeof decorations === 'function') continue
    decorations.between(0, view.state.doc.length, (from, to, { spec }) => {
      if (spec.block === true && to > from) folds.push({ from, to })
    })
  }
  return folds
}

// Unfolds, in every pane, the stretches of one of them that are chosen.
function unfold(panes: readonly EditorView[], pane: EditorView, chosen: (fold: Fold) => boolean) {
  const indexes = foldsOf(pane).flatMap((fold, index) => (chosen(fold) ? [index] : []))
  if (indexes.length === 0) return
  for (const view of panes) {
    const folds = foldsOf(view)
    view.dispatch({
      effects: indexes.flatMap((index) => {
        const fold = folds[index]
        return fold === undefined ? [] : [uncollapseUnchanged.of(fold.from)]
      }),
    })
  }
}

// The layout is settled when this many frames in a row left the scrolling where it was.
const STILL_FRAMES = 3
const MOST_FRAMES = 30

// Scrolls a place of a pane to the middle, out of its fold if it is in one. The panes are aligned,
// and the removed lines of the unified view are measured, only in the frames after they are made,
// which moves what is below; so the place is held at the middle until nothing moves any more, or
// until the reader does something.
function scrollTo({ panes, scroller }: Shown, pane: EditorView, position: number) {
  unfold(panes, pane, ({ from, to }) => from <= position && position <= to)
  const centre = () =>
    pane.dispatch({ effects: EditorView.scrollIntoView(position, { y: 'center' }) })
  const reader = new AbortController()
  for (const input of ['wheel', 'pointerdown', 'keydown', 'touchstart']) {
    scroller.addEventListener(input, () => reader.abort(), {
      capture: true,
      passive: true,
      signal: reader.signal,
    })
  }
  let last: number | null = null
  let still = 0
  let frames = 0
  const hold = () => {
    // Taken over by the reader, or switched or closed meanwhile.
    if (reader.signal.aborted || !scroller.isConnected) return
    still = scroller.scrollTop === last ? still + 1 : 0
    last = scroller.scrollTop
    frames += 1
    if (still >= STILL_FRAMES || frames >= MOST_FRAMES) {
      reader.abort()
      return
    }
    centre()
    requestAnimationFrame(hold)
  }
  centre()
  requestAnimationFrame(hold)
}

function placeOf({ pane, scroller }: Shown): Place {
  const { top, height } = scroller.getBoundingClientRect()
  const middle = top + height / 2 - pane.documentTop
  return {
    // Beside or among removed lines, this is the new version's next line.
    middle: middle > pane.contentHeight ? null : pane.lineBlockAtHeight(middle).from,
    folded: foldsOf(pane).map(({ from }) => from),
  }
}

function showPlace(shown: Shown, { middle, folded }: Place) {
  unfold(shown.panes, shown.pane, ({ from }) => !folded.includes(from))
  if (middle !== null) scrollTo(shown, shown.pane, middle)
}

// The place in the new version of a place in the old one: for a removed line, what follows it.
function newPlaceOf(chunks: readonly Chunk[], position: number): number {
  let shift = 0
  for (const { fromA, toA, fromB, toB } of chunks) {
    if (position < fromA) break
    if (position < toA) return fromB
    shift = toB - toA
  }
  return position + shift
}

function paneExtensions(label: string, line: number | null, colours: Extension): Extension[] {
  return [
    EditorState.readOnly.of(true),
    lineNumbers(),
    bracketMatching(),
    keymap.of(defaultKeymap),
    colours,
    markedLine(line),
    editorTheme,
    EditorView.contentAttributes.of({ 'aria-label': label }),
  ]
}

interface Versions {
  oldVersion: TextVersion
  newVersion: TextVersion
  oldLine: number | null
  newLine: number | null
}

// Where a view starts when there is no place to keep: at the marked line, the new version's when
// both have one, or else at the first change.
function showStart(
  shown: Shown,
  chunks: readonly Chunk[],
  { oldLine, newLine }: Versions,
  oldPane: EditorView | null,
  oldDoc: EditorState['doc'],
) {
  const { pane } = shown
  const { doc } = pane.state
  // A change at the end of the text may start past it.
  const held = (position: number) => Math.min(position, doc.length)
  if (newLine !== null) scrollTo(shown, pane, lineStart(doc, newLine))
  else if (oldLine !== null) {
    const position = lineStart(oldDoc, oldLine)
    if (oldPane !== null) scrollTo(shown, oldPane, position)
    else scrollTo(shown, pane, held(newPlaceOf(chunks, position)))
  } else if (chunks[0] !== undefined) scrollTo(shown, pane, held(chunks[0].fromB))
}

function showSideBySide(parent: HTMLElement, versions: Versions, place: Place | null): Shown {
  const { oldVersion, newVersion, oldLine, newLine } = versions
  const oldLanguage = languageOfPath(oldVersion.path)
  const newLanguage = languageOfPath(newVersion.path)
  const oldColours = new Compartment()
  const newColours = new Compartment()
  let destroyed = false
  const merge = new MergeView({
    parent,
    a: {
      doc: oldVersion.text,
      extensions: paneExtensions(
        `Old version of ${oldVersion.path}`,
        oldLine,
        oldColours.of(loadedLanguage(oldLanguage)?.editor ?? []),
      ),
    },
    b: {
      doc: newVersion.text,
      extensions: paneExtensions(
        `New version of ${newVersion.path}`,
        newLine,
        newColours.of(loadedLanguage(newLanguage)?.editor ?? []),
      ),
    },
    collapseUnchanged: FOLDING,
    highlightChanges: true,
    gutter: true,
  })
  const shown: Shown = {
    pane: merge.b,
    panes: [merge.a, merge.b],
    scroller: merge.dom,
    destroy: () => {
      destroyed = true
      merge.destroy()
    },
  }
  if (place !== null) showPlace(shown, place)
  else showStart(shown, merge.chunks, versions, merge.a, merge.a.state.doc)
  for (const { view, language, colours } of [
    { view: merge.a, language: oldLanguage, colours: oldColours },
    { view: merge.b, language: newLanguage, colours: newColours },
  ]) {
    if (loadedLanguage(language) !== null) continue
    loadLanguage(language).then(
      ({ editor }) => {
        if (!destroyed) view.dispatch({ effects: colours.reconfigure(editor) })
      },
      // Without its language the text stays plain.
      () => {},
    )
  }
  return shown
}

function showUnified(parent: HTMLElement, versions: Versions, place: Place | null): Shown {
  const { oldVersion, newVersion, newLine } = versions
  // Split into lines as the editor does it, so that both views find the same changes.
  const oldDoc = EditorState.create({ doc: oldVersion.text }).doc
  const view = new EditorView({
    parent,
    doc: newVersion.text,
    extensions: [
      // Before the theme, whose border and outline it takes away.
      fillingHeight,
      paneExtensions(
        `Unified versions of ${newVersion.path}`,
        newLine,
        loadedLanguage(languageOfPath(newVersion.path))?.editor ?? [],
      ),
      unifiedMergeView({
        original: oldDoc,
        mergeControls: false,
        collapseUnchanged: FOLDING,
        gutter: true,
      }),
    ],
  })
  const shown: Shown = {
    pane: view,
    panes: [view],
    scroller: view.scrollDOM,
    destroy: () => view.destroy(),
  }
  if (place !== null) showPlace(shown, place)
  else showStart(shown, getChunks(view.state)?.chunks ?? [], versions, null, oldDoc)
  return shown
}

function BothVersions({ oldVersion, newVersion, oldLine, newLine }: Versions) {
  const host = useRef<HTMLDivElement>(null)
  const shown = useRef<Shown | null>(null)
  // Where the reader was when the view was switched; null until then.
  const place = useRef<Place | null>(null)
  const [mode, setMode] = useState<VersionsView>(() => versionsView())
  const group = useId()
  const { path: oldPath, text: oldText } = oldVersion
  const { path: newPath, text: newText } = newVersion

  useEffect(() => {
    const parent = host.current
    if (parent === null) return
    const versions: Versions = {
      oldVersion: { path: oldPath, text: oldText },
      newVersion: { path: newPath, text: newText },
      oldLine,
      newLine,
    }
    let gone = false
    const show = () => {
      if (gone) return
      const make = mode === 'unified' ? showUnified : showSideBySide
      shown.current = make(parent, versions, place.current)
    }
    const language = languageOfPath(newPath)
    // The unified view draws its removed lines once, with the colours there are at that time, so it
    // waits for its language. Without it the text is plain.
    if (mode === 'unified' && loadedLanguage(language) === null)
      loadLanguage(language).then(show, show)
    else show()
    return () => {
      gone = true
      shown.current?.destroy()
      shown.current = null
    }
  }, [mode, oldPath, oldText, newPath, newText, oldLine, newLine])

  const choose = (next: VersionsView) => {
    // Read before the page changes under it.
    if (shown.current !== null) place.current = placeOf(shown.current)
    setMode(next)
    rememberVersionsView(next)
  }
  const choice = (value: VersionsView, text: string) => (
    <label>
      <input type="radio" name={group} checked={mode === value} onChange={() => choose(value)} />
      {text}
    </label>
  )

  return (
    <>
      <div className="versions-headings muted small">
        {mode === 'side-by-side' && (
          <>
            <span>Old</span>
            <span>New</span>
          </>
        )}
        <div className="versions-switch" role="radiogroup" aria-label="How the versions show">
          {choice('side-by-side', 'Side by side')}
          {choice('unified', 'Unified')}
        </div>
      </div>
      <div ref={host} className="versions" />
    </>
  )
}

// The old and the new version of a file next to each other, in a window over the app.
export function SideBySide({
  old: oldVersion,
  new: newVersion,
  repository,
  line,
  onClose,
}: {
  old: TextVersion
  new: TextVersion
  repository: { name: string; folder: string }
  // The line clicked, by its number in each version; null starts at the first change.
  line: { old: number | null; new: number | null } | null
  onClose: () => void
}) {
  const { path } = newVersion
  return (
    <WindowDialog
      label={`Both versions of ${path}`}
      name={
        <>
          <span className="mono small">
            {oldVersion.path === path ? path : `${oldVersion.path} → ${path}`}
          </span>{' '}
          <span className="muted small" title={repository.folder}>
            {repository.name}
          </span>
        </>
      }
      onClose={onClose}
    >
      {() => (
        <BothVersions
          oldVersion={oldVersion}
          newVersion={newVersion}
          oldLine={line?.old ?? null}
          newLine={line?.new ?? null}
        />
      )}
    </WindowDialog>
  )
}
