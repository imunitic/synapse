import { useState, type Dispatch } from 'react'
import { ChevronIcon, SettingsIcon } from '../components/icons.tsx'
import {
  addressOf,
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

// Round for a fragment, a diamond for an experience, and a ring around a pinned one.
function Mark({ entry }: { entry: BrainEntry }) {
  const label =
    entry.type === 'experience' ? 'Experience' : entry.pinned ? 'Pinned fragment' : 'Fragment'
  return (
    <span className="brain-mark" role="img" aria-label={label}>
      <svg width="14" height="14" viewBox="0 0 14 14" fill="currentColor" aria-hidden="true">
        {entry.type === 'experience' ? (
          <path d="M7 3l4 4-4 4-4-4z" />
        ) : (
          <circle cx="7" cy="7" r="3" />
        )}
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
}: {
  entry: BrainEntry
  glow: GlowKind | undefined
  active: boolean
  onOpen: () => void
}) {
  const line = lineOf(entry)
  return (
    <button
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

  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Brain</h2>
        <button
          className="icon-button"
          aria-label="Settings of the brain"
          title="Settings of the brain"
          onClick={openSettings}
        >
          <SettingsIcon />
        </button>
      </div>
      {list.status === 'loading' && <p className="panel-empty">Loading…</p>}
      {list.status === 'failed' && (
        <p className="panel-empty" role="alert">
          {list.error}
        </p>
      )}
      {list.status === 'ready' && list.data.state === 'off' && (
        <div className="panel-empty">
          <p>
            The brain is switched off by the setting <span className="mono">SYNAPSE_BRAIN</span>.
          </p>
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
                      const page: Page = {
                        kind: 'brain-entry',
                        id: addressOf(entry),
                        title: tabTitleOf(entry),
                      }
                      return (
                        <EntryLine
                          key={page.id}
                          entry={entry}
                          glow={glowOf(entry, glows)}
                          active={state.activeId === pageId(page)}
                          onOpen={() => dispatch({ type: 'openPage', page })}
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
