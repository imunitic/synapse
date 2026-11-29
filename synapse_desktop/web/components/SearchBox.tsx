// The box of a search, over the top right corner of what it looks in: the word, which match is
// shown, and moving to the one before or after.

import { useEffect, useRef } from 'react'
import type { SearchKey } from '../domain/search.ts'
import { ArrowDownIcon, ArrowUpIcon, CloseIcon } from './icons.tsx'

export function SearchBox({
  label,
  query,
  said,
  asked,
  opens,
  onQuery,
  onOlder,
  onNewer,
  onClose,
}: {
  label: string
  query: string
  // What is said about the matches.
  said: string
  // Goes up each time the search is asked for, which puts the person in its box again.
  asked: number
  // Whether a key is the one that opens this search.
  opens: (key: SearchKey, platform: string) => boolean
  onQuery: (query: string) => void
  onOlder: () => void
  onNewer: () => void
  onClose: () => void
}) {
  const box = useRef<HTMLInputElement>(null)

  useEffect(() => {
    box.current?.focus()
    box.current?.select()
  }, [asked])

  return (
    <div className="search-box" role="search" aria-label={label}>
      <input
        ref={box}
        aria-label="Search for"
        placeholder="Search"
        spellCheck={false}
        value={query}
        onChange={(event) => onQuery(event.target.value)}
        onKeyDown={(event) => {
          if (event.nativeEvent.isComposing) return
          if (event.key === 'Escape') onClose()
          else if (event.key === 'Enter') (event.shiftKey ? onNewer : onOlder)()
          else if (opens(event, navigator.platform)) event.currentTarget.select()
          else return
          event.preventDefault()
        }}
      />
      <span className="muted small search-count" role="status">
        {said}
      </span>
      <button
        className="icon-button"
        aria-label="Previous match"
        title="Previous match (Enter)"
        onClick={onOlder}
      >
        <ArrowUpIcon />
      </button>
      <button
        className="icon-button"
        aria-label="Next match"
        title="Next match (Shift+Enter)"
        onClick={onNewer}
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
