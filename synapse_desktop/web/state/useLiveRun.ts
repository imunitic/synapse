// Following a run that is going on.

import { useCallback, useMemo, useState } from 'react'
import { readRecordedSession } from '../domain/activity.ts'
import { readExecution } from '../domain/executions.ts'
import { changingCalls, liveSession } from '../domain/live.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from './useLoad.ts'
import { useWatch } from './useWatch.ts'

// The record of a run that is going on is read again this often, whether or not a session has
// started yet: the folder watch cannot be relied on for it (a host may not report the change in
// time), and waiting for a session before polling would never see the session start.
const REFRESH_MS = 2000

// The transcript of a session that is going on is read again this often. The folder watch cannot be
// relied on for it: a file that grows through a handle the writer keeps open raises no event on
// macOS, so without this the activity would only show when the step ends.
const TRANSCRIPT_MS = 2000

// What is followed of a run.
export interface LiveRun {
  // Whether the run was going on when its record was last read.
  going: boolean
  // How many finished actions can have changed files: it goes up when the changes are worth asking.
  calls: number
}

const NONE: LiveRun = { going: false, calls: 0 }

// The actions that can have changed files in the session of a run that is going on, counted from its
// transcript as it grows. Reads nothing
// when there is no run; a transcript that is not there yet is no activity, not an error.
export function useLiveRun(executionId: string | null, records?: string): LiveRun {
  // Whether the last read of the record showed the run going on: only then is there anything to poll.
  const [running, setRunning] = useState(false)
  const loadRecord = useCallback(
    () =>
      executionId === null
        ? Promise.resolve(null)
        : readExecution(transport, executionId, records).then((record) => {
            setRunning(record.summary.status === 'running')
            return { id: executionId, record }
          }),
    [executionId, records],
  )
  const { state, reload } = useLoad(
    loadRecord,
    executionId === null || !running ? undefined : REFRESH_MS,
  )
  const [changes, setChanges] = useState(0)
  useWatch('work', () => {
    if (executionId === null) return
    reload()
    // The transcript grows under the watched folder; with no session there is none to read.
    if (running) setChanges((n) => n + 1)
  })

  const loaded = state.status === 'ready' ? state.data : null
  const live = useMemo(
    () =>
      loaded === null || loaded.id !== executionId
        ? null
        : liveSession(loaded.record.events, loaded.record.summary),
    [loaded, executionId],
  )
  const transcript = live?.transcript ?? null

  const loadTranscript = useCallback(async () => {
    if (transcript === null) return null
    try {
      return {
        path: transcript,
        activity: readRecordedSession(await transport.readText(transcript)),
      }
    } catch {
      return null
    }
  }, [transcript])
  const { state: read } = useLoad(
    loadTranscript,
    transcript === null ? undefined : TRANSCRIPT_MS,
    changes,
  )

  // What was read for another session, such as the one before, is not this one's.
  const seen = read.status === 'ready' && read.data?.path === transcript ? read.data.activity : null
  if (loaded === null || loaded.id !== executionId) return NONE
  return {
    going: loaded.record.summary.status === 'running',
    calls: live === null || seen === null ? 0 : changingCalls(seen),
  }
}
