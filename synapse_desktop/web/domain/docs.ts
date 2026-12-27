// The documentation the app shows: the top page, docs/README.md, and the user and CLI sections,
// each with the chapters its SUMMARY.md lists; and what a link on a page leads to. Paths are those
// of the repository, with `/` between their names.

import { visibleTitle } from './outline.ts'

// A part of the documentation the app holds.
export type DocsSection = 'user' | 'cli'

// The sections, in the order the documentation site shows them.
export const DOCS_SECTIONS: readonly { id: DocsSection; title: string }[] = [
  { id: 'user', title: 'User guide' },
  { id: 'cli', title: 'CLI' },
]

export const FIRST_PAGE = 'docs/README.md'

// Where the documentation site is published, with the developer section the app does not hold.
export const DOCS_SITE = 'https://imunitic.github.io/synapse/'

const REPOSITORY_FILES = 'https://github.com/imunitic/synapse/blob/main/'

// A line of a section's table of contents.
export interface DocsChapter {
  path: string
  title: string
  // How far the chapter is nested under others, 0 for none.
  depth: number
  // The part of the section it is in, when SUMMARY.md names one above it.
  group?: string
}

// A page of the documentation the app holds.
export interface DocsPage {
  path: string
  // The page's first level-1 heading, or else its path.
  title: string
  text: string
  // null for the top page, which is in no section.
  section: DocsSection | null
}

// The documentation the app holds: each section's chapters in order, and every page by its path.
export interface Docs {
  chapters: Readonly<Record<DocsSection, readonly DocsChapter[]>>
  pages: ReadonlyMap<string, DocsPage>
}

// The chapters a SUMMARY.md lists, in its order. `folder` is the folder the file is in. A `# Part`
// heading names the group of what follows it; the first heading is the file's own title.
export function parseSummary(folder: string, text: string): DocsChapter[] {
  const chapters: DocsChapter[] = []
  // The indents of the list items the current one is nested in.
  const indents: number[] = []
  let titled = false
  let group: string | undefined
  for (const line of text.split(/\r?\n/)) {
    const heading = /^#\s+(.+?)\s*$/.exec(line)
    if (heading !== null) {
      if (titled) group = heading[1]
      titled = true
      continue
    }
    const entry = /^(\s*)([-*]\s+)?\[([^\]]+)\]\(([^)\s]+)\)\s*$/.exec(line)
    if (entry === null) continue
    const [, indent = '', bullet, title = '', target = ''] = entry
    const path = resolveDocsPath(`${folder}/SUMMARY.md`, target)
    if (path === null) continue
    if (bullet === undefined) indents.length = 0
    else {
      while ((indents.at(-1) ?? -1) >= indent.length) indents.pop()
      indents.push(indent.length)
    }
    const depth = Math.max(indents.length - 1, 0)
    chapters.push({
      path,
      title: visibleTitle(title),
      depth,
      ...(group === undefined ? {} : { group }),
    })
  }
  return chapters
}

// The page shown for a path: that page, or the first one where there is no path or no such page.
export function shownPage(docs: Docs, path: string | undefined): DocsPage | undefined {
  return docs.pages.get(path ?? FIRST_PAGE) ?? docs.pages.get(FIRST_PAGE)
}

function sectionOf(path: string): DocsSection | null {
  return DOCS_SECTIONS.find(({ id }) => path.startsWith(`docs/${id}/`))?.id ?? null
}

// The documentation made of the given files, by path: the pages, and each section's SUMMARY.md,
// which is its table of contents and no page.
export function buildDocs(files: Readonly<Record<string, string>>): Docs {
  const pages = new Map<string, DocsPage>()
  for (const [path, text] of Object.entries(files)) {
    if (path.endsWith('/SUMMARY.md')) continue
    const heading = /^#\s+(.+)$/m.exec(text)?.[1]
    const title = heading === undefined ? path : visibleTitle(heading)
    pages.set(path, { path, title, text, section: sectionOf(path) })
  }
  const chapters = (section: DocsSection) =>
    parseSummary(`docs/${section}`, files[`docs/${section}/SUMMARY.md`] ?? '')
  return { pages, chapters: { user: chapters('user'), cli: chapters('cli') } }
}

// The chapters before and after a page in its section. The top page has neither.
export function neighbours(
  docs: Docs,
  path: string,
): { previous?: DocsChapter; next?: DocsChapter } {
  const section = docs.pages.get(path)?.section
  if (section === null || section === undefined) return {}
  const chapters = docs.chapters[section]
  const at = chapters.findIndex((chapter) => chapter.path === path)
  if (at < 0) return {}
  const previous = chapters[at - 1]
  const next = chapters[at + 1]
  return { ...(previous ? { previous } : {}), ...(next ? { next } : {}) }
}

function decoded(text: string): string {
  try {
    return decodeURIComponent(text)
  } catch {
    return text
  }
}

// The repository path a relative address in the file at `from` points to, without its `#` and `?`
// parts, or null when it is no relative address or leads out of the repository. An address with
// nothing before its `#` is the file itself.
export function resolveDocsPath(from: string, address: string): string | null {
  if (/^([a-z][a-z0-9+.-]*:|\/)/i.test(address)) return null
  const name = decoded(address.split(/[#?]/, 1)[0] ?? '')
  if (name === '') return from
  const parts = from.split('/').slice(0, -1)
  for (const part of name.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') {
      if (parts.length === 0) return null
      parts.pop()
    } else {
      parts.push(part)
    }
  }
  return parts.join('/')
}

// What a link on a page leads to: a page of the documentation here, an address for the system
// browser, or nothing.
export type DocsLink =
  { kind: 'page'; path: string; heading?: string } | { kind: 'web'; url: string } | { kind: 'none' }

// The address of a developer page on the documentation site, or null for any other file.
function sitePage(path: string): string | null {
  if (path === 'docs/developer') return `${DOCS_SITE}developer/`
  if (!path.startsWith('docs/developer/') || !path.endsWith('.md')) return null
  const page = path.slice('docs/'.length).replace(/README\.md$/, 'index.md')
  return DOCS_SITE + encodeURI(page.replace(/\.md$/, '.html'))
}

// Where the link `href` on the page at `from` leads. A page the app holds is `page`, with the heading
// after `#` when there is one. An `http` or `https` address is `web`, unchanged. Any other file of
// the repository is `web` too: a developer page at its place on the documentation site, the rest in
// the repository's files on GitHub. An empty address, one of another scheme, one from the root and
// one that leads out of the repository are `none`.
export function resolveDocsLink(docs: Docs, from: string, href: string): DocsLink {
  if (/^https?:\/\//i.test(href)) return { kind: 'web', url: href }
  const path = href === '' ? null : resolveDocsPath(from, href)
  if (path === null) return { kind: 'none' }
  const hash = href.indexOf('#')
  const heading = hash < 0 ? '' : decoded(href.slice(hash + 1))
  if (docs.pages.has(path)) {
    return heading === '' ? { kind: 'page', path } : { kind: 'page', path, heading }
  }
  const address = sitePage(path) ?? REPOSITORY_FILES + encodeURI(path)
  return {
    kind: 'web',
    url: heading === '' ? address : `${address}#${encodeURIComponent(heading)}`,
  }
}

// Gives the headings of one page, taken in order, the ids the documentation site gives them: the
// heading's text in lower case, its letters, digits, `_` and `-` kept and each white space a
// hyphen. A repeated id gets a number after it.
export function headingIds(): (text: string) => string {
  const taken = new Set<string>()
  return (text) => {
    const base = text
      .trim()
      .toLowerCase()
      .replace(/[^\p{Alphabetic}\p{N}_\-\s]/gu, '')
      .replace(/\s/g, '-')
    let id = base
    for (let n = 1; taken.has(id); n++) id = `${base}-${n}`
    taken.add(id)
    return id
  }
}
