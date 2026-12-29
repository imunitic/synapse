// The side panel of the brain.

import { useEffect, useRef, useState, type Dispatch, type Ref } from 'react'
import { BrainOff } from '../components/BrainOff.tsx'
import { ChevronIcon, MapIcon, PersonalityIcon, SettingsIcon } from '../components/icons.tsx'
import {
  addressOf,
  entryAt,
  lineOf,
  readOpenTopics,
  tabTitleOf,
  topicsOf,
  writeOpenTopics,
  type BrainEntry,
  type BrainTopic,
} from '../domain/brain.ts'
import type { Glows } from '../domain/brain-glow.ts'
import { useBrain } from '../state/brain.ts'
import { pageId, type Action, type Page, type ShellState } from '../state/state.ts'

type GlowKind = 'used' | 'stopped'

function glowOf(entry: BrainEntry, glows: Glows): GlowKind | undefined {
  const glow = glows.get(entry.id)
  if (glow === undefined) return undefined
  return glow.stopped ? 'stopped' : 'used'
}

// A topic glows as its entries do, red when one of them stopped a command.
function topicGlowOf(topic: BrainTopic, glows: Glows): GlowKind | undefined {
  const kinds = topic.entries.map((entry) => glowOf(entry, glows))
  return kinds.includes('stopped') ? 'stopped' : kinds.find((kind) => kind !== undefined)
}

function markLabelOf(entry: BrainEntry): string {
  if (entry.type === 'experience') return 'Experience'
  if (entry.type === 'intention') return 'Intention'
  return entry.pinned ? 'Pinned fragment' : 'Fragment'
}

function MarkShape({ type }: { type: BrainEntry['type'] }) {
  if (type === 'experience') return <path d="M7 3l4 4-4 4-4-4z" />
  if (type === 'intention') return <path d="M7 3l4 7.5H3z" />
  return <circle cx="7" cy="7" r="3" />
}

// Round for a fragment, a triangle for an intention, a diamond for an experience, and a ring around
// a pinned one.
function Mark({ entry }: { entry: BrainEntry }) {
  return (
    <span className="brain-mark" role="img" aria-label={markLabelOf(entry)}>
      <svg width="14" height="14" viewBox="0 0 14 14" fill="currentColor" aria-hidden="true">
        <MarkShape type={entry.type} />
        {entry.pinned && <circle cx="7" cy="7" r="5.75" fill="none" stroke="currentColor" />}
      </svg>
    </span>
  )
}

function Stopped({ glow }: { glow: GlowKind | undefined }) {
  return glow === 'stopped' ? <span className="brain-stopped">stopped a command</span> : null
}

function EntryLine({
  entry,
  glow,
  active,
  onOpen,
  ref,
}: {
  entry: BrainEntry
  glow: GlowKind | undefined
  active: boolean
  onOpen: () => void
  ref: Ref<HTMLButtonElement> | undefined
}) {
  const line = lineOf(entry)
  return (
    <button
      ref={ref}
      className="tree-item brain-item brain-entry"
      data-glow={glow}
      title={line}
      aria-current={active ? 'true' : undefined}
      onClick={onOpen}
    >
      <Mark entry={entry} />
      <span className="tree-name">{line}</span>
      <Stopped glow={glow} />
    </button>
  )
}

// What the brain holds, by topic, with a search over it.
export function BrainPanel({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const { list, glows } = useBrain()
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState(() => readOpenTopics(localStorage))
  const searching = query.trim() !== ''

  function toggle(topic: string) {
    const next = new Set(open)
    if (!next.delete(topic)) next.add(topic)
    setOpen(next)
    writeOpenTopics(localStorage, next)
  }

  const openSettings = () =>
    dispatch({ type: 'openPage', page: { kind: 'settings', section: 'brain' } })

  const entries = list.status === 'ready' && list.data.state === 'ready' ? list.data.entries : []
  const topics = topicsOf(entries, query)

  const mapShows = state.activeId === pageId({ kind: 'brain-map' })
  const marked = state.brainMarked
  const markedEntry = marked === null ? undefined : entryAt(entries, marked)
  const markedLine = useRef<HTMLButtonElement>(null)
  // The mark whose line was brought into view, so that a topic shut after that stays shut.
  const revealed = useRef<string | null>(null)

  // Brings the line of a newly marked entry into view. What hides the line is put away first, and
  // the render after that comes back here to scroll.
  useEffect(() => {
    if (marked === null) revealed.current = null
    if (!mapShows || markedEntry === undefined || marked === revealed.current) return
    const { topic } = markedEntry
    const hidden = topicsOf([markedEntry], query).length === 0
    if (hidden) setQuery('')
    if (!open.has(topic)) {
      const next = new Set([...open, topic])
      setOpen(next)
      writeOpenTopics(localStorage, next)
      return
    }
    if (hidden) return
    revealed.current = marked
    markedLine.current?.scrollIntoView({ block: 'nearest' })
  }, [mapShows, marked, markedEntry, open, query])

  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Brain</h2>
        <div className="row panel-header-actions">
          <button
            className="icon-button"
            aria-label="Open the map"
            title="Open the map"
            onClick={() => dispatch({ type: 'openPage', page: { kind: 'brain-map' } })}
          >
            <MapIcon />
          </button>
          <button
            className="icon-button"
            aria-label="Open the personality"
            title="Open the personality"
            onClick={() => dispatch({ type: 'openPage', page: { kind: 'personality' } })}
          >
            <PersonalityIcon />
          </button>
          <button
            className="icon-button"
            aria-label="Settings of the brain"
            title="Settings of the brain"
            onClick={openSettings}
          >
            <SettingsIcon />
          </button>
        </div>
      </div>
      {list.status === 'loading' && <p className="panel-empty">Loading…</p>}
      {list.status === 'failed' && (
        <p className="panel-empty" role="alert">
          {list.error}
        </p>
      )}
      {list.status === 'ready' && list.data.state === 'off' && (
        <div className="panel-empty">
          <BrainOff />
          <button className="secondary" onClick={openSettings}>
            Open the settings
          </button>
        </div>
      )}
      {list.status === 'ready' && list.data.state === 'ready' && entries.length === 0 && (
        <p className="panel-empty">The brain is empty. It fills as agents work and learn.</p>
      )}
      {entries.length > 0 && (
        <>
          <div className="panel-search" role="search">
            <input
              type="search"
              aria-label="Search the brain"
              placeholder="Search the brain"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
            />
          </div>
          <div className="tree" role="group" aria-label="What the brain holds">
            {topics.length === 0 && <p className="panel-empty">Nothing matches.</p>}
            {topics.map((topic) => {
              const unfolded = searching || open.has(topic.topic)
              const glow = unfolded ? undefined : topicGlowOf(topic, glows)
              return (
                <div key={topic.topic}>
                  <button
                    className="tree-item tree-folder brain-item"
                    data-glow={glow}
                    aria-expanded={unfolded}
                    // A search opens every topic it finds something in, and the kept choice stays.
                    disabled={searching}
                    onClick={() => toggle(topic.topic)}
                  >
                    <ChevronIcon open={unfolded} />
                    <span className="tree-name">{topic.label}</span>
                    <Stopped glow={glow} />
                    <span className="brain-count">{topic.entries.length}</span>
                  </button>
                  {unfolded &&
                    topic.entries.map((entry) => {
                      const address = addressOf(entry)
                      const isMarked = mapShows && marked === address
                      const page: Page = {
                        kind: 'brain-entry',
                        id: address,
                        title: tabTitleOf(entry),
                      }
                      return (
                        <EntryLine
                          key={page.id}
                          entry={entry}
                          glow={glowOf(entry, glows)}
                          active={isMarked || state.activeId === pageId(page)}
                          ref={isMarked ? markedLine : undefined}
                          onOpen={() =>
                            dispatch(
                              mapShows
                                ? { type: 'markBrainEntry', address: isMarked ? null : address }
                                : { type: 'openPage', page },
                            )
                          }
                        />
                      )
                    })}
                </div>
              )
            })}
          </div>
        </>
      )}
    </>
  )
}
