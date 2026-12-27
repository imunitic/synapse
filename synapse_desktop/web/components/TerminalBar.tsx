// The bar under a terminal.

import { useEffect, useMemo, useState } from 'react'
import type { FolderPosition } from '../../shared/changes.ts'
import type { FollowedHarness } from '../domain/activity.ts'
import {
  barUsage,
  sessionFigures,
  tokensText,
  type ConversationStart,
} from '../domain/terminal-bar.ts'
import { TERMINAL_LABELS } from '../state/state.ts'
import { useUsage } from '../state/useUsage.ts'
import { band } from '../domain/usage.ts'
import { transport } from '../transport/index.ts'

// How often the folder's repository is read again while the terminal shows.
const POSITION_MS = 5_000

// What the bar is told about its terminal.
export type TerminalBarProps = {
  // The folder the terminal works in now, once it is known.
  folder: string | null
  // The harness the session runs from the start, if it does.
  harness: FollowedHarness | null
  // The latest conversation the session follows, with the effort and model its source told.
  conversation: ({ harness: FollowedHarness; lines: readonly string[] } & ConversationStart) | null
  visible: boolean
}

// The bar under a terminal of the Terminals page: where it works (the repository, its branch and
// the lines changed against HEAD), then the harness, its model, effort, what this session used and
// the harness's limits. A part with no figure is left out.
export function TerminalBar({ folder, harness, conversation, visible }: TerminalBarProps) {
  const position = useFolderPosition(folder, visible)
  const { event, now } = useUsage()

  const shown = conversation?.harness ?? harness
  // A long session has many lines: they are read again only when they change.
  const followedHarness = conversation?.harness ?? null
  const lines = conversation?.lines ?? null
  const effort = conversation?.effort ?? null
  const model = conversation?.model ?? null
  const figures = useMemo(
    () =>
      followedHarness === null || lines === null
        ? null
        : sessionFigures(followedHarness, lines, { effort, model }),
    [followedHarness, lines, effort, model],
  )
  const windows = shown === null ? [] : barUsage(event, shown, now)

  return (
    <div className="terminal-bar" aria-label="Where the terminal works">
      {position !== null && (
        <span className="terminal-bar-group terminal-bar-place">
          <strong className="terminal-bar-name">{position.name}</strong>
          {position.head !== null && <span className="terminal-bar-head">⎇ {position.head}</span>}
          {(position.added !== 0 || position.removed !== 0) && (
            <span>
              <span className="terminal-bar-added">+{position.added}</span>{' '}
              <span className="terminal-bar-removed">−{position.removed}</span>
            </span>
          )}
        </span>
      )}
      {shown !== null && (
        <span className="terminal-bar-group terminal-bar-harness">
          <span className="terminal-bar-harness-name">{TERMINAL_LABELS[shown]}</span>
          {figures?.model != null && <span className="terminal-bar-model">{figures.model}</span>}
          {figures?.effort != null && <span>{figures.effort}</span>}
          {figures?.tokens != null && <span>this session {tokensText(figures.tokens)} tokens</span>}
          {figures?.spendUsd != null && <span>this session ${figures.spendUsd.toFixed(2)}</span>}
          {windows.map((w) => (
            <span
              key={w.name}
              className={`terminal-bar-limit terminal-bar-limit-${band(w.percent)}`}
            >
              {w.name} {w.percent}%
            </span>
          ))}
        </span>
      )}
    </div>
  )
}

// Where a folder is, read when it changes and every few seconds while the terminal and the window
// show. A read that fails keeps the last answer.
function useFolderPosition(folder: string | null, visible: boolean): FolderPosition | null {
  const [read, setRead] = useState<{ folder: string; position: FolderPosition } | null>(null)

  useEffect(() => {
    if (folder === null || !visible) return
    let gone = false
    const ask = () => {
      if (document.visibilityState !== 'visible') return
      transport
        .folderPosition(folder)
        .then((position) => {
          if (!gone) setRead({ folder, position })
        })
        .catch(() => undefined)
    }
    ask()
    const timer = setInterval(ask, POSITION_MS)
    document.addEventListener('visibilitychange', ask)
    return () => {
      gone = true
      clearInterval(timer)
      document.removeEventListener('visibilitychange', ask)
    }
  }, [folder, visible])

  return read?.position ?? null
}
