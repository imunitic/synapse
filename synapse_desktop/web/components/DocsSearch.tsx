// The search box of the documentation's top bar, and under it what it found: each match with its
// page, its heading and the text around it.

import { useMemo, useState } from 'react'
import { docs } from '../domain/docs-loader.ts'
import { searchDocs, searchIndex, type DocsMatch, type DocsPart } from '../domain/docs-search.ts'
import { DOCS_SECTIONS } from '../domain/docs.ts'
import { matchSummary } from '../domain/search.ts'

// The documentation's text by heading, made at the first search.
let indexed: DocsPart[] | undefined

// The search box and its list of matches. `onOpen` is given the match the person picks.
export function DocsSearch({ onOpen }: { onOpen: (match: DocsMatch) => void }) {
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState(false)
  // The match Enter opens.
  const [chosen, setChosen] = useState(0)
  const { matches, total } = useMemo(
    () => searchDocs(query === '' ? [] : (indexed ??= searchIndex(docs)), query),
    [query],
  )
  const shown = open && query.trim() !== ''

  function go(match: DocsMatch | undefined) {
    if (!match) return
    setOpen(false)
    onOpen(match)
  }

  function choose(to: number) {
    const at = Math.max(0, Math.min(to, matches.length - 1))
    setChosen(at)
    document.getElementById(`docs-match-${at}`)?.scrollIntoView({ block: 'nearest' })
  }

  return (
    <div
      className="docs-search"
      role="search"
      aria-label="Documentation"
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false)
      }}
    >
      <input
        type="search"
        aria-label="Search the docs"
        placeholder="Search the docs"
        spellCheck={false}
        value={query}
        onChange={(event) => {
          setQuery(event.target.value)
          setOpen(true)
          setChosen(0)
        }}
        onFocus={() => setOpen(true)}
        onKeyDown={(event) => {
          if (event.nativeEvent.isComposing) return
          if (event.key === 'Escape') setOpen(false)
          else if (event.key === 'Enter') {
            if (shown) go(matches[chosen])
            else setOpen(true)
          } else if (event.key === 'ArrowDown') choose(chosen + 1)
          else if (event.key === 'ArrowUp') choose(chosen - 1)
          else return
          event.preventDefault()
        }}
      />
      {shown && (
        // A press here leaves the box focused: not every webview gives a clicked button the focus.
        <div className="docs-results" onMouseDown={(event) => event.preventDefault()}>
          <div className="docs-results-count" role="status">
            {total > matches.length
              ? `${matches.length} of ${total} matches`
              : matchSummary(query, -1, total)}
          </div>
          <ul>
            {matches.map((match, at) => (
              <li key={`${match.path}#${match.heading ?? ''}`}>
                <button
                  id={`docs-match-${at}`}
                  aria-current={at === chosen ? 'true' : undefined}
                  onClick={() => go(match)}
                >
                  <b>{match.title}</b>
                  <small>
                    {[DOCS_SECTIONS.find(({ id }) => id === match.section)?.title, match.page]
                      .filter(Boolean)
                      .join(' / ')}
                  </small>
                  <span>
                    {match.snippet.before}
                    {match.snippet.found && <mark>{match.snippet.found}</mark>}
                    {match.snippet.after}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  )
}
