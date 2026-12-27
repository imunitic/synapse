// The search of a terminal, over its top right corner. It looks in what the terminal holds: every
// match is marked, and the one shown is moved among them, from the newest back.

import type { SearchAddon } from '@xterm/addon-search'
import { useEffect, useState } from 'react'
import { matchSummary } from '../domain/search.ts'
import { opensTerminalSearch } from '../domain/terminal-search.ts'
import { SearchBox } from './SearchBox.tsx'

// The colours of the matches on the terminal's background, which is dark in either theme.
const MARKS = {
  matchBackground: '#4c4580',
  matchOverviewRuler: '#7c6fd6',
  activeMatchBackground: '#8a6a10',
  // The shown match is selected too, and the selection lies over its background.
  activeMatchBorder: '#f5c518',
  activeMatchColorOverviewRuler: '#d9a400',
}

// The search in a terminal's text, over the xterm.js search addon.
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
  const [query, setQuery] = useState('')
  const [found, setFound] = useState({ resultIndex: -1, resultCount: 0 })

  useEffect(() => {
    const listening = addon.onDidChangeResults(setFound)
    return () => listening.dispose()
  }, [addon])

  const older = (text: string) => addon.findPrevious(text, { decorations: MARKS })

  return (
    <SearchBox
      label="Search the terminal"
      query={query}
      said={matchSummary(query, found.resultIndex, found.resultCount)}
      asked={asked}
      opens={opensTerminalSearch}
      onQuery={(text) => {
        setQuery(text)
        older(text)
      }}
      onOlder={() => older(query)}
      onNewer={() => addon.findNext(query, { decorations: MARKS })}
      onClose={onClose}
    />
  )
}
