// The search of the documentation the app holds: a phrase looked for in the titles, headings and
// text of its pages, as they read once rendered.

import { fromMarkdown } from 'mdast-util-from-markdown'
import { gfmFromMarkdown } from 'mdast-util-gfm'
import { gfm } from 'micromark-extension-gfm'
import {
  DOCS_SECTIONS,
  FIRST_PAGE,
  headingIds,
  type Docs,
  type DocsPage,
  type DocsSection,
} from './docs.ts'

// The most matches a search lists.
export const DOCS_MATCH_LIMIT = 50

// How much of the text a snippet shows before and after what was found, in characters.
const BEFORE = 40
const AFTER = 80

// The text under one heading of a page, up to the next heading.
export interface DocsPart {
  path: string
  // The id of the heading, none for the page's title and what is under it.
  heading?: string
  page: string
  section: DocsSection | null
  // The heading's text, or the page's title.
  title: string
  text: string
}

// A part of the documentation a search found.
export interface DocsMatch extends DocsPart {
  // The text around what was found. `found` is empty where only the title matches.
  snippet: { before: string; found: string; after: string }
}

// The parts of the Markdown tree that are looked at here.
interface Node {
  type: string
  depth?: number
  value?: string
  children?: Node[]
}

// The blocks whose children are blocks, which read apart from each other.
const CONTAINERS = new Set([
  'root',
  'blockquote',
  'list',
  'listItem',
  'table',
  'tableRow',
  'footnoteDefinition',
])

// The text a node shows. Images and HTML show none.
function textOf(node: Node): string {
  if (node.type === 'text' || node.type === 'inlineCode' || node.type === 'code') {
    return node.value ?? ''
  }
  if (node.type === 'break') return ' '
  return (node.children ?? []).map(textOf).join(CONTAINERS.has(node.type) ? ' ' : '')
}

const spaced = (text: string) => text.replace(/\s+/g, ' ').trim()

function partsOf(page: DocsPage): DocsPart[] {
  const tree: Node = fromMarkdown(page.text, {
    extensions: [gfm()],
    mdastExtensions: [gfmFromMarkdown()],
  })
  const idOf = headingIds()
  const whole = { path: page.path, page: page.title, section: page.section }
  let part: DocsPart = { ...whole, title: page.title, text: '' }
  const parts = [part]
  let titled = false
  const visit = (node: Node) => {
    if (node.type === 'heading') {
      const title = textOf(node)
      const id = idOf(title)
      // The page's title opens the page at its top, with the text under it.
      if (node.depth === 1 && !titled && parts.length === 1) {
        titled = true
        return
      }
      part = { ...whole, heading: id, title: spaced(title), text: '' }
      parts.push(part)
    } else if (CONTAINERS.has(node.type)) {
      node.children?.forEach(visit)
    } else {
      part.text = spaced(`${part.text} ${textOf(node)}`)
    }
  }
  visit(tree)
  return parts
}

// The parts of every page: the first page, then each section's chapters in their order, then the
// pages no SUMMARY.md lists.
export function searchIndex(docs: Docs): DocsPart[] {
  const listed = DOCS_SECTIONS.flatMap(({ id }) => docs.chapters[id].map(({ path }) => path))
  return [...new Set([FIRST_PAGE, ...listed, ...docs.pages.keys()])].flatMap((path) => {
    const page = docs.pages.get(path)
    return page ? partsOf(page) : []
  })
}

// The text around the `length` characters at `at`, cut between words, with `…` where more is.
function snippet(text: string, at: number, length: number): DocsMatch['snippet'] {
  const end = at + length
  let start = 0
  if (at > BEFORE) {
    const space = text.indexOf(' ', at - BEFORE)
    start = space >= 0 && space < at ? space + 1 : at - BEFORE
  }
  let stop = text.length
  if (text.length > end + AFTER) {
    const space = text.lastIndexOf(' ', end + AFTER)
    stop = space > end ? space : end + AFTER
  }
  return {
    before: (start > 0 ? '…' : '') + text.slice(start, at),
    found: text.slice(at, end),
    after: text.slice(end, stop) + (stop < text.length ? '…' : ''),
  }
}

// The parts that hold the phrase, in any case of letters: those of a page whose title holds it
// first, then those whose heading does, then those whose text does. `total` counts them all.
export function searchDocs(
  index: readonly DocsPart[],
  query: string,
): { matches: DocsMatch[]; total: number } {
  const phrase = spaced(query)
  if (phrase === '') return { matches: [], total: 0 }
  const wanted = new RegExp(phrase.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'iu')
  const ranked: DocsMatch[][] = [[], [], []]
  for (const part of index) {
    const titled = wanted.test(part.title)
    const found = wanted.exec(part.text)
    if (!titled && !found) continue
    const rank = !titled ? 2 : part.heading === undefined ? 0 : 1
    ranked[rank]?.push({
      ...part,
      snippet: found
        ? snippet(part.text, found.index, found[0].length)
        : { ...snippet(part.text, 0, 0), found: '' },
    })
  }
  const all = ranked.flat()
  return { matches: all.slice(0, DOCS_MATCH_LIMIT), total: all.length }
}
