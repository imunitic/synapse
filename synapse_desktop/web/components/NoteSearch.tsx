// The search of a note page, on a line of its own at the top of the page that stays in view as the
// page scrolls. It looks in the text the page shows: every match is marked, and the one shown is
// moved among them from the top down. The marks are CSS highlights over ranges of the text, so the
// elements React made are left as they are.

import { useEffect, useState, type RefObject } from 'react'
import { findInPieces, opensNoteSearch, type Piece } from '../domain/note-search.ts'
import { matchSummary } from '../domain/search.ts'
import { usePageVisible } from '../state/page-visible.tsx'
import { SearchBox } from './SearchBox.tsx'

// The names the marks are styled by, in shell.css.
const MARKS = 'note-search'
const SHOWN_MARK = 'note-search-shown'

// What a match runs across but not out of.
const BLOCKS =
  'p, li, h1, h2, h3, h4, h5, h6, pre, td, th, dt, dd, summary, blockquote, div, section, article'

// Text that is not the note's: the search itself, the labels of buttons, drawings.
const SKIPPED = '[role="search"], button, script, style, svg'

// The text of the page, piece by piece in the order it shows.
function textNodes(root: HTMLElement): Text[] {
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: (node) =>
      node.parentElement?.closest(SKIPPED) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
  })
  const nodes: Text[] = []
  for (let node = walker.nextNode(); node !== null; node = walker.nextNode()) {
    nodes.push(node as Text)
  }
  return nodes
}

// Where `query` is in the page's text.
function rangesOf(root: HTMLElement, query: string): Range[] {
  if (query === '') return []
  const nodes = textNodes(root)
  const blocks = nodes.map((node) => node.parentElement?.closest(BLOCKS) ?? null)
  const pieces: Piece[] = nodes.map((node, i) => ({
    text: node.data,
    continues: i > 0 && blocks[i] === blocks[i - 1],
  }))
  return findInPieces(pieces, query).map(({ start, end }) => {
    const range = document.createRange()
    range.setStart(nodes[start.piece]!, start.offset)
    range.setEnd(nodes[end.piece]!, end.offset)
    return range
  })
}

// The element the page scrolls in.
function scrollerOf(element: HTMLElement): HTMLElement {
  for (let at = element.parentElement; at !== null; at = at.parentElement) {
    const { overflowY } = getComputedStyle(at)
    if ((overflowY === 'auto' || overflowY === 'scroll') && at.scrollHeight > at.clientHeight) {
      return at
    }
  }
  return document.scrollingElement as HTMLElement
}

// The first match that is not above what shows, or the first of all.
function firstInView(ranges: readonly Range[], root: HTMLElement): number {
  const top = scrollerOf(root).getBoundingClientRect().top
  const at = ranges.findIndex((range) => range.getBoundingClientRect().bottom > top)
  return Math.max(at, 0)
}

// Brings a match into view: the folded section it is in is opened, and when it is out of view the
// page scrolls to put it in the middle.
function reveal(range: Range) {
  const element = range.startContainer.parentElement
  if (element === null) return
  const folded = element.closest('details')
  if (folded !== null && !folded.open && element.closest('summary') === null) folded.open = true
  // A block that scrolls on its own, such as a wide code block, shows the match first.
  element.scrollIntoView({ block: 'nearest', inline: 'nearest' })
  const scroller = scrollerOf(element)
  const view = scroller.getBoundingClientRect()
  const box = range.getBoundingClientRect()
  // The top of the view is under the search.
  const top = view.top + 56
  if (box.top >= top && box.bottom <= view.bottom) return
  scroller.scrollTop += box.top + box.height / 2 - (view.top + view.bottom) / 2
}

// The search in the text of a note's page, which marks the matches and steps through them.
export function NoteSearch({
  root,
  asked,
  onClose,
}: {
  // The page searched.
  root: RefObject<HTMLElement | null>
  // Goes up each time the search is asked for, which puts the person in its box again.
  asked: number
  onClose: () => void
}) {
  const visible = usePageVisible()
  const [query, setQuery] = useState('')
  const [ranges, setRanges] = useState<readonly Range[]>([])
  const [shown, setShown] = useState(0)

  // The matches are found again when the page's text changes: the note read again, another note
  // opened in the tab. The one shown stays where it was.
  useEffect(() => {
    const page = root.current
    if (page === null || query === '') return
    const observer = new MutationObserver((records) => {
      const search = page.querySelector('[role="search"]')
      if (records.every((record) => search?.contains(record.target))) return
      const found = rangesOf(page, query)
      setRanges(found)
      setShown((at) => Math.min(at, Math.max(found.length - 1, 0)))
    })
    observer.observe(page, { childList: true, subtree: true, characterData: true })
    return () => observer.disconnect()
  }, [root, query])

  // The marks are those of the page that shows; another tab's page may have a search of its own.
  useEffect(() => {
    if (!visible || typeof Highlight === 'undefined') return
    CSS.highlights.set(MARKS, new Highlight(...ranges.filter((_, i) => i !== shown)))
    const current = ranges[shown]
    if (current !== undefined) CSS.highlights.set(SHOWN_MARK, new Highlight(current))
    return () => {
      CSS.highlights.delete(MARKS)
      CSS.highlights.delete(SHOWN_MARK)
    }
  }, [visible, ranges, shown])

  // To the match `by` places on, round from either end.
  const move = (by: number) => {
    if (ranges.length === 0) return
    const next = (shown + by + ranges.length) % ranges.length
    setShown(next)
    reveal(ranges[next]!)
  }

  return (
    <SearchBox
      label="Search the note"
      query={query}
      said={matchSummary(query, ranges.length === 0 ? -1 : shown, ranges.length)}
      asked={asked}
      opens={opensNoteSearch}
      enterGoesDown
      onQuery={(text) => {
        setQuery(text)
        const page = root.current
        const found = page === null ? [] : rangesOf(page, text)
        // A new word starts at its first match from the top of what shows.
        const first = page === null ? 0 : firstInView(found, page)
        setRanges(found)
        setShown(first)
        if (found[first] !== undefined) reveal(found[first])
      }}
      onOlder={() => move(-1)}
      onNewer={() => move(1)}
      onClose={onClose}
    />
  )
}
