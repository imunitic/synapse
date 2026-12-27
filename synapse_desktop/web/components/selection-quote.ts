// What is selected in a note's body, as a review comment quotes it. The body's buttons, comment
// boxes and image placeholders are not the note's text, so neither a quote nor the rendered text
// holds any of theirs.

const NOT_NOTE = 'button, .note-comment-box, .note-image-loading, .note-image-failed'

// The text selected in a note, to be commented on.
export interface SelectedQuote {
  quote: string
  // The path of the nearest paired heading the selection starts under, null above the first one.
  section: string | null
  // Where the selection is in the window.
  rect: DOMRect
}

// The text of the note body, or of a piece of it, as the page renders it. A rendered table holds
// no whitespace between its cells or rows, so it is put there.
export function renderedText(node: Node): string {
  const copy = node.cloneNode(true) as Element | DocumentFragment
  for (const other of copy.querySelectorAll(NOT_NOTE)) other.remove()
  for (const part of copy.querySelectorAll('th, td, tr, tbody')) {
    if (part.previousElementSibling) part.before(part.matches('th, td') ? ' ' : '\n')
  }
  return copy.textContent ?? ''
}

// The selection as a quote of the note body in `article`, or null when nothing of the body's text
// is selected or the selection reaches outside it.
export function selectedQuote(article: Element, selection: Selection | null): SelectedQuote | null {
  if (selection === null || selection.rangeCount === 0 || selection.isCollapsed) return null
  const range = selection.getRangeAt(0).cloneRange()
  if (!article.contains(range.startContainer)) return null
  if (!article.contains(range.endContainer)) {
    // Selecting the last block whole can end the range after the body, with none of the note's
    // text there. The Comment button itself sits between the body and what follows it.
    const beyond = range.cloneRange()
    beyond.setStart(article, article.childNodes.length)
    if (renderedText(beyond.cloneContents()).trim() !== '') return null
    range.setEnd(article, article.childNodes.length)
  }
  const common = range.commonAncestorContainer
  const holder = common instanceof Element ? common : common.parentElement
  if (holder?.closest(NOT_NOTE)) return null
  const quote = renderedText(range.cloneContents()).trim()
  if (quote === '') return null
  const start = range.startContainer.childNodes[range.startOffset] ?? range.startContainer
  const heading = [...article.querySelectorAll<HTMLElement>('[data-section]')]
    .filter(
      (one) =>
        one.contains(start) ||
        (one.compareDocumentPosition(start) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0,
    )
    .at(-1)
  return { quote, section: heading?.dataset.section ?? null, rect: range.getBoundingClientRect() }
}
