// The documentation's page: the top bar, one page of the documentation, and its headings beside it.

import { useEffect, useLayoutEffect, useReducer, useRef, useState } from 'react'
import { DocsMarkdown } from '../components/DocsMarkdown.tsx'
import { DocsSearch } from '../components/DocsSearch.tsx'
import { ArrowLeftIcon, ArrowRightIcon, HomeIcon } from '../components/icons.tsx'
import { PictureViewing } from '../components/ImageViewer.tsx'
import { WebLink } from '../components/WebLink.tsx'
import { WideSwitch } from '../components/WideSwitch.tsx'
import {
  DOCS_SECTIONS,
  DOCS_SITE,
  FIRST_PAGE,
  neighbours,
  shownPage,
  type DocsChapter,
  type DocsLink,
} from '../domain/docs.ts'
import {
  back,
  currentPlace,
  forward,
  keepPlace,
  scrolled,
  startHistory,
  visit,
  type DocsHistory,
} from '../domain/docs-history.ts'
import { docs, docsLogo } from '../domain/docs-loader.ts'
import { isDocsWide, setDocsWide } from '../domain/docs-wide.ts'
import type { Page } from '../state/state.ts'

interface Heading {
  id: string
  text: string
  level: string
}

// How far under the top of the page a heading counts as reached: the bar and a margin.
const REACHED_PX = 90

// The documentation's history while the app runs, which outlives its tab.
let visited: DocsHistory | undefined

// The page with this repository path, shown from the heading with this id, or else from its top;
// with no path, the place the documentation was left at.
export function DocsPage({
  path,
  heading,
  onOpen,
}: {
  path: string | undefined
  heading: string | undefined
  onOpen: (page: Page) => void
}) {
  visited ??= startHistory(docs)
  const page = shownPage(docs, path ?? currentPlace(visited).path)
  const view = useRef<HTMLDivElement>(null)
  const article = useRef<HTMLElement>(null)
  // The page and heading last brought into view.
  const brought = useRef<string | undefined>(undefined)
  // Puts the page back at the place last gone to, until the person moves: images that load change
  // the height.
  const holding = useRef<(() => void) | undefined>(undefined)
  // The heading last gone to, which counts as the current one where it cannot reach the top.
  const target = useRef<string | undefined>(undefined)
  const [headings, setHeadings] = useState<readonly Heading[]>([])
  const [current, setCurrent] = useState<string | undefined>(undefined)
  const [, rerender] = useReducer((n: number) => n + 1, 0)

  function hold(place: () => void) {
    holding.current = place
    place()
  }

  function goTo(id: string | undefined) {
    target.current = id
    hold(() => {
      const found =
        id === undefined ? null : article.current?.querySelector(`[id="${CSS.escape(id)}"]`)
      // Not returned from an effect: scrollIntoView can give a promise.
      ;(found ?? view.current)?.scrollIntoView()
    })
  }

  const scroller = () => view.current?.closest('.page-slot')

  // Notes the place that shows, for back, forward and the next opening.
  function note(history: DocsHistory) {
    visited = history
    keepPlace(history)
    rerender()
  }

  function returnTo(scroll: number) {
    hold(() => {
      const slot = scroller()
      if (slot) slot.scrollTop = scroll
    })
  }

  // Goes to a heading of the page that shows, or to its top, as a place back comes back from.
  function jump(id: string | undefined) {
    const slot = scroller()
    if (!slot || !visited) return
    const from = slot.scrollTop
    goTo(id)
    if (slot.scrollTop === from) return
    note(scrolled(visit(scrolled(visited, from), currentPlace(visited).path), slot.scrollTop))
  }

  useLayoutEffect(() => {
    if (!page || !visited) return
    const key = `${page.path}#${heading ?? ''}`
    if (brought.current === key) return
    brought.current = key
    // A page other than the history's is gone on to; the history's own is returned to.
    if (currentPlace(visited).path === page.path) returnTo(currentPlace(visited).scroll)
    else {
      note(visit(visited, page.path))
      goTo(heading)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [page?.path, heading])

  // A tab opened without a path takes the path it shows, which the side panel marks.
  useEffect(() => {
    if (path === undefined && page) onOpen({ kind: 'docs', path: page.path })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [path])

  useEffect(() => {
    const slot = scroller()
    if (!slot) return
    const keep = () => {
      // A hidden tab has no height and no position of its own.
      if (!visited || slot.clientHeight === 0) return
      visited = scrolled(visited, slot.scrollTop)
      keepPlace(visited)
    }
    const moved = () => {
      holding.current = undefined
    }
    const moves = ['wheel', 'touchstart', 'pointerdown', 'keydown']
    slot.addEventListener('scroll', keep, { passive: true })
    moves.forEach((type) => slot.addEventListener(type, moved, { passive: true }))
    return () => {
      slot.removeEventListener('scroll', keep)
      moves.forEach((type) => slot.removeEventListener(type, moved))
    }
  }, [])

  useLayoutEffect(() => {
    const found = article.current?.querySelectorAll('h2[id], h3[id]') ?? []
    setHeadings(
      [...found].map((h) => ({ id: h.id, text: h.textContent, level: h.tagName.toLowerCase() })),
    )
  }, [page?.path])

  useEffect(() => {
    const slot = scroller()
    if (!slot) return
    // The current heading is the last one that has reached the top. At the bottom the one gone to
    // counts, or else the last one.
    const mark = () => {
      const top = slot.getBoundingClientRect().top
      let at = 0
      headings.forEach(({ id }, index) => {
        const found = article.current?.querySelector(`[id="${CSS.escape(id)}"]`)
        if (found && found.getBoundingClientRect().top - top <= REACHED_PX) at = index
      })
      const bottom = slot.scrollTop + slot.clientHeight >= slot.scrollHeight - 2
      if (bottom && slot.scrollTop > 0) {
        const named = headings.findIndex(({ id }) => id === target.current)
        at = named >= at ? named : headings.length - 1
      }
      setCurrent(headings[at]?.id)
    }
    mark()
    slot.addEventListener('scroll', mark, { passive: true })
    return () => slot.removeEventListener('scroll', mark)
  }, [headings])

  if (page === undefined) return null

  function follow(link: Extract<DocsLink, { kind: 'page' }>) {
    if (link.path === page?.path) jump(link.heading)
    else onOpen({ kind: 'docs', path: link.path, ...(link.heading && { heading: link.heading }) })
  }

  const open = (to: string) => onOpen({ kind: 'docs', path: to })

  // Back or forward: to a place on the page that shows, or to another page.
  function walk(history: DocsHistory) {
    note(history)
    const place = currentPlace(history)
    if (place.path === page?.path) returnTo(place.scroll)
    else open(place.path)
  }
  const history = visited
  const section = DOCS_SECTIONS.find(({ id }) => id === page.section)
  const group = section && docs.chapters[section.id].find((c) => c.path === page.path)?.group
  const { previous, next } = neighbours(docs, page.path)
  const wide = isDocsWide()

  const pagerButton = (label: 'Previous' | 'Next', chapter: DocsChapter) => (
    <button className={`docs-${label.toLowerCase()}`} onClick={() => open(chapter.path)}>
      <small>{label}</small>
      {chapter.title}
    </button>
  )

  return (
    <div className={wide ? 'docs-view wide' : 'docs-view'} ref={view}>
      <header className="docs-bar">
        <span className="docs-brand">
          <img src={docsLogo} alt="" width="26" height="26" />
          Synapse
        </span>
        <div className="docs-history">
          <button
            aria-label="Back"
            title="Back"
            disabled={history.at === 0}
            onClick={() => walk(back(history))}
          >
            <ArrowLeftIcon />
          </button>
          <button
            aria-label="Forward"
            title="Forward"
            disabled={history.at === history.places.length - 1}
            onClick={() => walk(forward(history))}
          >
            <ArrowRightIcon />
          </button>
          <button
            aria-label="First page"
            title="First page"
            onClick={() => follow({ kind: 'page', path: FIRST_PAGE })}
          >
            <HomeIcon />
          </button>
        </div>
        <nav aria-label="Documentation sections">
          {DOCS_SECTIONS.map(({ id, title }) => (
            <button
              key={id}
              aria-current={id === page.section ? 'page' : undefined}
              onClick={() => open(`docs/${id}/README.md`)}
            >
              {title}
            </button>
          ))}
          <WebLink href={`${DOCS_SITE}developer/`}>Developer</WebLink>
        </nav>
        <DocsSearch
          onOpen={({ path, heading }) =>
            follow({ kind: 'page', path, ...(heading !== undefined && { heading }) })
          }
        />
        <WideSwitch
          subject="page"
          wide={wide}
          onChange={(chosen) => {
            setDocsWide(chosen)
            rerender()
          }}
        />
      </header>
      <div className="docs-columns">
        <div className="docs-column">
          {section && (
            <div className="docs-crumb">{[section.title, group].filter(Boolean).join(' / ')}</div>
          )}
          <article ref={article} onLoadCapture={() => holding.current?.()}>
            <PictureViewing>
              <DocsMarkdown text={page.text} path={page.path} follow={follow} />
            </PictureViewing>
          </article>
          <nav className="docs-pager" aria-label="Previous and next">
            {previous && pagerButton('Previous', previous)}
            {next && pagerButton('Next', next)}
          </nav>
        </div>
        {headings.length > 0 && (
          <nav className="docs-on-page" aria-label="On this page">
            <b>On this page</b>
            {headings.map(({ id, text, level }) => (
              <button
                key={id}
                className={level}
                aria-current={id === current ? 'location' : undefined}
                onClick={() => {
                  jump(id)
                  target.current = id
                  setCurrent(id)
                }}
              >
                {text}
              </button>
            ))}
          </nav>
        )}
      </div>
    </div>
  )
}
