// How the code index of each repository in the folder bar of a terminal session stands, for the Code
// tab, and bringing one up to date. Read when the tab is shown, when the folders kept change, which
// a branch switch does too, when the window comes back into use and when asked; now and then only
// while a refresh runs, and never while the tab is hidden.

import { useCallback, useEffect, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import type { CodeIndexState } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { onSessionFoldersChange } from './session-folders.ts'

// The code indexes of the folders in the bar.
export interface CodeIndexesState {
  // One for each folder, in the order of the bar; null until they are read.
  indexes: CodeIndexState[] | null
  // Why the last read, or the last start of a refresh, failed; what was read before it stays.
  error: string | null
}

// How long after an answer the states are asked for again while a refresh runs.
const RUNNING_MS = 3000

const NOTHING: CodeIndexesState = { indexes: null, error: null }

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// `folders` is null while the session's folder is not known, and where there is no Code tab.
export function useCodeIndexes(
  folders: readonly string[] | null,
  shown: boolean,
): {
  state: CodeIndexesState
  // Gives what was read, or null when it could not be.
  readAgain: () => Promise<CodeIndexState[] | null>
  // Over when the refresh is started, not when it ends: the state says so then.
  refreshIndex: (folder: string) => Promise<void>
} {
  // The folders as one text, as the list is a new one each time.
  const key = folders === null || !shown ? null : JSON.stringify(folders)
  const [read, setRead] = useState<{ key: string | null; state: CodeIndexesState }>({
    key: null,
    state: NOTHING,
  })
  const [tick, setTick] = useState(0)
  useEffect(() => onSessionFoldersChange(() => setTick((n) => n + 1)), [])
  const latest = useRef(key)
  latest.current = key
  // Reads are numbered, so that an answer that comes after that of a later read is let go.
  const asked = useRef(0)
  const answered = useRef(0)

  const ask = useCallback(async () => {
    if (key === null) return null
    const turn = ++asked.current
    const take = (next: (before: CodeIndexesState) => CodeIndexesState) => {
      if (latest.current !== key || turn < answered.current) return
      answered.current = turn
      // Shown before the reading is over, so that the refresh button, which turns until then, already
      // knows of a refresh that runs.
      flushSync(() =>
        setRead((before) => ({ key, state: next(before.key === key ? before.state : NOTHING) })),
      )
    }
    try {
      const indexes = await transport.codeStates(JSON.parse(key) as string[])
      take(() => ({ indexes, error: null }))
      return indexes
    } catch (error) {
      take((before) => ({ ...before, error: messageOf(error) }))
      return null
    }
  }, [key])

  useEffect(() => {
    void ask()
  }, [ask, tick])

  useEffect(() => {
    if (key === null) return
    const again = () => {
      if (document.visibilityState === 'visible') void ask()
    }
    window.addEventListener('focus', again)
    document.addEventListener('visibilitychange', again)
    return () => {
      window.removeEventListener('focus', again)
      document.removeEventListener('visibilitychange', again)
    }
  }, [key, ask])

  // Each answer sets the clock for the next read. A window that is out of sight lets it stop: coming
  // back to it reads them again.
  const running =
    key !== null && read.key === key && read.state.indexes?.some((one) => one.state === 'running')
  useEffect(() => {
    if (running !== true) return
    const timer = setTimeout(() => {
      if (document.visibilityState === 'visible') void ask()
    }, RUNNING_MS)
    return () => clearTimeout(timer)
  }, [running, read, ask])

  const refreshIndex = useCallback(
    async (folder: string) => {
      try {
        await transport.refreshCodeIndex(folder)
        await ask()
      } catch (error) {
        setRead((before) =>
          before.key === key
            ? { key, state: { ...before.state, error: messageOf(error) } }
            : before,
        )
      }
    },
    [key, ask],
  )

  return { state: read.key === key ? read.state : NOTHING, readAgain: ask, refreshIndex }
}
