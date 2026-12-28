import { describe, expect, it } from 'vitest'
import { docs as builtIn, docsImages } from './docs-loader.ts'
import {
  buildDocs,
  DOCS_SECTIONS,
  FIRST_PAGE,
  headingIds,
  neighbours,
  parseSummary,
  resolveDocsLink,
  resolveDocsPath,
} from './docs.ts'

const SUMMARY = `# Summary

[Widgets](README.md)

# Start here

- [Getting \`started\`](getting-started.md)

# Parts

- [Gadgets](gadgets.md)
  - [Cogs](cogs.md)
    - [Teeth](teeth.md)
  - [Springs](springs.md)
- [Levers](levers.md)
`

const docs = buildDocs({
  'docs/README.md': '# All about widgets\n',
  'docs/user/SUMMARY.md': SUMMARY,
  'docs/user/README.md': '# The `widget` guide\n',
  'docs/user/getting-started.md': 'No heading here.\n',
  'docs/user/gadgets.md': '## Not this\n\n# Gadgets\n',
  'docs/cli/SUMMARY.md': '# Summary\n\n[Commands](README.md)\n',
  'docs/cli/README.md': '# Commands\n',
})

describe('parseSummary', () => {
  it('gives the chapters in order, with their groups and nesting', () => {
    expect(parseSummary('docs/user', SUMMARY)).toEqual([
      { path: 'docs/user/README.md', title: 'Widgets', depth: 0 },
      {
        path: 'docs/user/getting-started.md',
        title: 'Getting started',
        depth: 0,
        group: 'Start here',
      },
      { path: 'docs/user/gadgets.md', title: 'Gadgets', depth: 0, group: 'Parts' },
      { path: 'docs/user/cogs.md', title: 'Cogs', depth: 1, group: 'Parts' },
      { path: 'docs/user/teeth.md', title: 'Teeth', depth: 2, group: 'Parts' },
      { path: 'docs/user/springs.md', title: 'Springs', depth: 1, group: 'Parts' },
      { path: 'docs/user/levers.md', title: 'Levers', depth: 0, group: 'Parts' },
    ])
  })
})

describe('buildDocs', () => {
  it('takes a page’s title from its first level-1 heading', () => {
    expect(docs.pages.get('docs/user/README.md')?.title).toBe('The widget guide')
    expect(docs.pages.get('docs/user/gadgets.md')?.title).toBe('Gadgets')
    expect(docs.pages.get('docs/user/getting-started.md')?.title).toBe(
      'docs/user/getting-started.md',
    )
  })

  it('knows each page’s section, and makes no page of a SUMMARY.md', () => {
    expect(docs.pages.get(FIRST_PAGE)?.section).toBeNull()
    expect(docs.pages.get('docs/cli/README.md')?.section).toBe('cli')
    expect(docs.pages.has('docs/user/SUMMARY.md')).toBe(false)
  })
})

describe('neighbours', () => {
  it('gives the chapters on both sides, within the section', () => {
    const { previous, next } = neighbours(docs, 'docs/user/gadgets.md')
    expect(previous?.path).toBe('docs/user/getting-started.md')
    expect(next?.path).toBe('docs/user/cogs.md')
  })

  it('has no previous at the start of a section and none for the top page', () => {
    expect(neighbours(docs, 'docs/user/README.md').previous).toBeUndefined()
    expect(neighbours(docs, 'docs/cli/README.md')).toEqual({})
    expect(neighbours(docs, FIRST_PAGE)).toEqual({})
  })
})

describe('resolveDocsLink', () => {
  const from = 'docs/user/gadgets.md'
  const link = (href: string) => resolveDocsLink(docs, from, href)

  it('keeps another page and a heading in the app', () => {
    expect(link('getting-started.md')).toEqual({
      kind: 'page',
      path: 'docs/user/getting-started.md',
    })
    expect(link('../cli/README.md#%C3%A9t%C3%A9')).toEqual({
      kind: 'page',
      path: 'docs/cli/README.md',
      heading: 'été',
    })
    expect(link('../README.md')).toEqual({ kind: 'page', path: FIRST_PAGE })
    expect(link('#cogs')).toEqual({ kind: 'page', path: from, heading: 'cogs' })
  })

  it('leaves a web address as it is', () => {
    expect(link('https://example.com/a?b#c')).toEqual({
      kind: 'web',
      url: 'https://example.com/a?b#c',
    })
  })

  it('opens a developer page on the documentation site', () => {
    const site = 'https://imunitic.github.io/synapse/developer/'
    expect(link('../developer/README.md')).toEqual({ kind: 'web', url: `${site}index.html` })
    expect(link('../developer/brain.md#what-is-recorded')).toEqual({
      kind: 'web',
      url: `${site}brain.html#what-is-recorded`,
    })
    expect(link('../developer/')).toEqual({ kind: 'web', url: site })
  })

  it('opens any other file of the repository on GitHub', () => {
    const files = 'https://github.com/imunitic/synapse/blob/main/'
    expect(link('../../ci/check.cjs#L3')).toEqual({ kind: 'web', url: `${files}ci/check.cjs#L3` })
    expect(link('missing.md')).toEqual({ kind: 'web', url: `${files}docs/user/missing.md` })
  })

  it('leads nowhere out of the repository or by another scheme', () => {
    for (const href of ['', '../../../secret', '/etc/passwd', 'javascript:alert(1)', 'file:///x']) {
      expect(link(href)).toEqual({ kind: 'none' })
    }
  })
})

describe('headingIds', () => {
  // What mdBook makes of the same headings.
  it('gives the site’s ids', () => {
    const id = headingIds()
    const headings = [
      'synapse.conf — the one file',
      'Read_Only & more  spaced',
      'Same',
      'Same',
      'Same-1',
      'Été 2 (x) A<B>',
      '- lead -- dash -',
      '!!!',
      '(!)',
    ]
    expect(headings.map(id)).toEqual([
      'synapseconf--the-one-file',
      'read_only--more--spaced',
      'same',
      'same-1',
      'same-1-1',
      'été-2-x-ab',
      '--lead----dash--',
      '',
      '-1',
    ])
  })
})

describe('the built-in documentation', () => {
  const pages = [...builtIn.pages.values()]

  it('holds the top page and the user and CLI sections only', () => {
    expect(builtIn.pages.has(FIRST_PAGE)).toBe(true)
    for (const page of pages) {
      expect(page.path).toMatch(/^docs\/(README\.md|(user|cli)\/[^/]+\.md)$/)
    }
  })

  it('has a page for every chapter', () => {
    for (const { id } of DOCS_SECTIONS) {
      expect(builtIn.chapters[id].length).toBeGreaterThan(1)
      for (const chapter of builtIn.chapters[id]) {
        expect(builtIn.pages.get(chapter.path)?.section).toBe(id)
      }
    }
  })

  it('holds every image its pages use', () => {
    const used = pages.flatMap((page) =>
      [...page.text.replace(/`[^`\n]*`/g, '').matchAll(/!\[[^\]]*\]\(([^)\s]+)/g)].map((match) =>
        resolveDocsPath(page.path, match[1] ?? ''),
      ),
    )
    expect(used.length).toBeGreaterThan(0)
    expect(used.filter((path) => !docsImages.has(path ?? ''))).toEqual([])
  })
})
