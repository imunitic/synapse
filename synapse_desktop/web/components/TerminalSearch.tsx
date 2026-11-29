// The search of a terminal, over its top right corner. It looks in what the terminal holds: every
// match is marked, and the one shown is moved among them, from the newest back.

import type { SearchAddon } from '@xterm/addon-search'
import { useEffect, useRef, useState } from 'react'
import { matchSummary, opensTerminalSearch } from '../domain/terminal-search.ts'
import { ArrowDownIcon, ArrowUpIcon, CloseIcon } from './icons.tsx'

// The colours of the matches on the terminal's background, which is dark in either theme.
const MARKS = {
  matchBackground: '#4c4580',
  matchOverviewRuler: '#7c6fd6',
  activeMatchBackground: '#8a6a10',
  // The shown match is selected too, and the selection lies over its background.
  activeMatchBorder: '#f5c518',
  activeMatchColorOverviewRuler: '#d9a400',
}

export function TerminalSearch({
  addon,
  asked,
  onClose,
}: {
  addon: SearchAddon
  // Goes up each time the search is asked for, which puts the person in its box again.
  asked: number
  onClose: () => void
}) {
  const box = useRef<HTMLInputElement>(null)
  const [query, setQuery] = useState('')
  const [found, setFound] = useState({ resultIndex: -1, resultCount: 0 })

  useEffect(() => {
    const listening = addon.onDidChangeResults(setFound)
    return () => listening.dispose()
  }, [addon])

  useEffect(() => {
    box.current?.focus()
    box.current?.select()
  }, [asked])

  const older = (text: string) => addon.findPrevious(text, { decorations: MARKS })
  const newer = (text: string) => addon.findNext(text, { decorations: MARKS })

  return (
    <div className="terminal-search" role="search" aria-label="Search the terminal">
      <input
        ref={box}
        aria-label="Search for"
        placeholder="Search"
        spellCheck={false}
        value={query}
        onChange={(event) => {
          setQuery(event.target.value)
          older(event.target.value)
        }}
        onKeyDown={(event) => {
          if (event.nativeEvent.isComposing) return
          if (event.key === 'Escape') onClose()
          else if (event.key === 'Enter') (event.shiftKey ? newer : older)(query)
          else if (opensTerminalSearch(event, navigator.platform)) event.currentTarget.select()
          else return
          event.preventDefault()
        }}
      />
      <span className="muted small terminal-search-count" role="status">
        {matchSummary(query, found.resultIndex, found.resultCount)}
      </span>
      <button
        className="icon-button"
        aria-label="Previous match"
        title="Previous match (Enter)"
        onClick={() => older(query)}
      >
        <ArrowUpIcon />
      </button>
      <button
        className="icon-button"
        aria-label="Next match"
        title="Next match (Shift+Enter)"
        onClick={() => newer(query)}
      >
        <ArrowDownIcon />
      </button>
      <button
        className="icon-button"
        aria-label="Close the search"
        title="Close (Escape)"
        onClick={onClose}
      >
        <CloseIcon />
      </button>
    </div>
  )
}
