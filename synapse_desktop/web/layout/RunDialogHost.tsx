import { useCallback, useEffect, useState } from 'react'
import type { RunPrefill } from '../domain/app-link.ts'
import { describePipeline } from '../domain/pipelines.ts'
import { folderPrefill, harnessesInFolder } from '../domain/run-input.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from '../state/config.tsx'
import { useLoad } from '../state/useLoad.ts'
import { onSessionFoldersChange, sessionFoldersOf } from '../state/session-folders.ts'
import type { RunSelection } from '../../shared/transport.ts'
import type { Page, TerminalSession } from '../state/state.ts'
import { RunDialog } from '../components/RunDialog.tsx'

// The run dialog of a pipeline opened from outside its page. It reads the pipeline for the first
// step's prompt preview and its declared input; the dialog works while that is pending, and
// without them when the pipeline cannot be read or has problems. Over the Terminals page, its folder
// starts as the one of the harness on screen, unless a link gives one.
export function RunDialogHost({
  pipeline,
  link,
  onClose,
  onStarted,
  onStartInteractive,
  page,
  terminals,
  activeTerminal,
}: {
  pipeline: string
  // What a link fills the dialog in with; none when it was not opened by one.
  link?: RunPrefill
  onClose: () => void
  onStarted: (executionId: string) => void
  onStartInteractive: (
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
  // The page the dialog opens over.
  page: Page | undefined
  terminals: TerminalSession[]
  // The terminal the Terminals page shows.
  activeTerminal: string | null
}) {
  const load = useCallback(() => describePipeline(transport, pipeline), [pipeline])
  const { state } = useLoad(load)
  const { state: config } = useConfig()
  // The warning follows the folders recorded for the harnesses.
  const [, setFoldersTick] = useState(0)
  useEffect(() => onSessionFoldersChange(() => setFoldersTick((n) => n + 1)), [])
  // Taken once as the dialog opens: the dialog is keyed by its opening, so each one takes it again.
  const [prefill] = useState(() => folderPrefill(page, activeTerminal, terminals, sessionFoldersOf))

  const firstStep =
    state.status === 'ready' && state.data.ok ? state.data.description.steps[0]?.name : undefined
  // The declared input, null when there is none or the pipeline cannot be read.
  const input =
    state.status === 'loading'
      ? undefined
      : state.status === 'ready' && state.data.ok
        ? state.data.description.input
        : null

  return (
    <RunDialog
      pipeline={pipeline}
      firstStep={firstStep}
      firstStepPending={state.status === 'loading'}
      input={input}
      onClose={onClose}
      onStarted={onStarted}
      onStartInteractive={onStartInteractive}
      defaultFolder={config.status === 'ready' ? (config.config.terminalFolder ?? '') : ''}
      prefill={prefill}
      link={link}
      harnessesIn={(folder) => harnessesInFolder(folder, terminals, sessionFoldersOf)}
    />
  )
}
