import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { DocsMarkdown } from '../components/DocsMarkdown.tsx'
import { docs as builtIn } from './docs-loader.ts'
import { DOCS_MATCH_LIMIT, searchDocs, searchIndex } from './docs-search.ts'
import { buildDocs } from './docs.ts'

const docs = buildDocs({
  'docs/README.md': '# All about widgets\n\nStart with the gadgets.\n',
  'docs/user/SUMMARY.md': '# Summary\n\n[Gadgets](gadgets.md)\n- [Cogs](cogs.md)\n',
  'docs/user/gadgets.md': [
    'A line before the title.',
    '# Gadgets',
    'A gadget has a **spring** and a [lever](cogs.md).',
    '## Oiling `cogs`',
    'Use a soft\nbrush, never a hose.',
    '```sh\nwidget oil --all\n```',
    '| Part | Metal |\n| --- | --- |\n| Spring | Steel |',
    '<!-- a hidden remark -->',
    '## Oiling `cogs`',
    'Twice a year.',
  ].join('\n\n'),
  'docs/user/cogs.md': '# Cogs\n\nA cog turns another.\n',
  'docs/cli/SUMMARY.md': '# Summary\n',
  'docs/cli/loose.md': '# Loose ends\n',
})
const index = searchIndex(docs)
const found = (query: string) =>
  searchDocs(index, query).matches.map(({ path, heading }) =>
    heading === undefined ? path : `${path}#${heading}`,
  )

describe('searchDocs', () => {
  it('finds a phrase in the text, under the heading it is below', () => {
    expect(found('SOFT  brush')).toEqual(['docs/user/gadgets.md#oiling-cogs'])
    expect(found('widget oil --all')).toEqual(['docs/user/gadgets.md#oiling-cogs'])
    expect(found('Spring Steel')).toEqual(['docs/user/gadgets.md#oiling-cogs'])
    expect(found('twice a year')).toEqual(['docs/user/gadgets.md#oiling-cogs-1'])
  })

  it('reads the text as it shows, without its marks', () => {
    expect(found('a spring and a lever.')).toEqual(['docs/user/gadgets.md'])
    expect(found('hidden remark')).toEqual([])
    expect(found('cogs.md')).toEqual([])
  })

  it('lists page titles first, then headings, then text', () => {
    expect(found('cog')).toEqual([
      'docs/user/cogs.md',
      'docs/user/gadgets.md#oiling-cogs',
      'docs/user/gadgets.md#oiling-cogs-1',
    ])
    expect(found('gadget')).toEqual(['docs/user/gadgets.md', 'docs/README.md'])
  })

  it('finds pages no SUMMARY.md lists, and the first page', () => {
    expect(found('loose ends')).toEqual(['docs/cli/loose.md'])
    expect(found('start with')).toEqual(['docs/README.md'])
  })

  it('gives the text around what was found', () => {
    const [match] = searchDocs(index, 'never').matches
    expect(match).toMatchObject({ page: 'Gadgets', title: 'Oiling cogs', section: 'user' })
    expect(match?.snippet.before).toBe('Use a soft brush, ')
    expect(match?.snippet.found).toBe('never')
    expect(match?.snippet.after.startsWith(' a hose. widget oil')).toBe(true)
  })

  it('cuts a long text between words, around what was found', () => {
    const long = buildDocs({
      'docs/README.md': `# Long\n\n${'alpha '.repeat(30)}needle${' omega'.repeat(30)}\n`,
    })
    const [match] = searchDocs(searchIndex(long), 'needle').matches
    expect(match?.snippet.before).toMatch(/^…(alpha )+$/)
    expect(match?.snippet.before.length).toBeLessThanOrEqual(41)
    expect(match?.snippet.after).toMatch(/^( omega)+…$/)
    expect(match?.snippet.after.length).toBeLessThanOrEqual(81)
  })

  it('shows the start of the text where only the title matches', () => {
    const [match] = searchDocs(index, 'all about').matches
    expect(match?.snippet).toEqual({ before: '', found: '', after: 'Start with the gadgets.' })
  })

  it('takes the query as text, not as a pattern, and finds nothing for an empty one', () => {
    expect(found('(.*)')).toEqual([])
    expect(searchDocs(index, '  ')).toEqual({ matches: [], total: 0 })
  })

  it('lists no more than the limit, and counts them all', () => {
    const many = buildDocs({
      'docs/README.md': `# Many\n\n${'## Bolt\n\n'.repeat(DOCS_MATCH_LIMIT + 3)}`,
    })
    const result = searchDocs(searchIndex(many), 'bolt')
    expect(result.matches).toHaveLength(DOCS_MATCH_LIMIT)
    expect(result.total).toBe(DOCS_MATCH_LIMIT + 3)
  })
})

describe('the built-in documentation', () => {
  it('opens each match at a heading its page has', () => {
    const parts = searchIndex(builtIn)
    for (const [path, page] of builtIn.pages) {
      const html = renderToStaticMarkup(
        createElement(DocsMarkdown, { text: page.text, path, follow: () => undefined }),
      )
      const ids = new Set([...html.matchAll(/<h[1-6] id="([^"]*)"/g)].map((match) => match[1]))
      const wanted = parts.flatMap((part) =>
        part.path === path && part.heading !== undefined ? [part.heading] : [],
      )
      expect(
        wanted.filter((id) => !ids.has(id)),
        path,
      ).toEqual([])
    }
  })
})
