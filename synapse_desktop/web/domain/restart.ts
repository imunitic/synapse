// Starting a run again: a new run with the pipeline, input, folder and name of an earlier run's
// record, started the way the run dialog starts one. The earlier record is only read.

import { selectionArgs } from '../../shared/selection.ts'
import type { RunSelection, Transport } from '../../shared/transport.ts'
import { parseRecord, readRunName, type ExecutionStatus } from './executions.ts'
import { checkProblems } from './input-declaration.ts'
import { interactiveProblem, writeFolder } from './run-input.ts'

// Whether a run can be started again: one that is over. A run that a terminal of the app still runs
// is going on, whatever its record says.
export function canRestart(status: ExecutionStatus, terminalLive: boolean): boolean {
  return !terminalLive && ['completed', 'failed', 'interrupted'].includes(status)
}

// Whether a run can be continued: one that is over without having completed. A run in a terminal of
// the app that is still going, its own or that of the run that started it, is not over.
export function canContinue(status: ExecutionStatus, terminalLive: boolean): boolean {
  return !terminalLive && ['failed', 'interrupted'].includes(status)
}

// What the record of the run says it was started with. Throws when the record cannot be read, or
// names no folder.
async function readStart(transport: Transport, id: string) {
  const { recordsDir } = await transport.getPaths()
  if (recordsDir === null) throw new Error('there is no work directory')
  const text = await transport.readText(`${recordsDir}/${id}/execution.json`).catch(() => null)
  const record = text === null ? null : parseRecord(id, text)
  if (record === null) throw new Error(`the record of ${id} could not be read`)
  const folder = record.directory ?? ''
  if (folder.trim() === '') throw new Error(`the record of ${id} names no folder`)
  return {
    pipeline: record.pipeline,
    folder,
    selection: record.selection,
    // No input is null, or absent, in the record.
    input: record.state.initial_input ?? undefined,
    name: (await readRunName(transport, id)) ?? undefined,
  }
}

// Why the pipeline cannot be run interactively, or null when it can. A check that failed counts as
// a reason.
async function whyNoTerminal(
  transport: Transport,
  pipeline: string,
  selection: RunSelection | undefined,
): Promise<string | null> {
  try {
    return interactiveProblem(
      await transport.cli('synapse-pipeline', [
        'check',
        pipeline,
        '--interactive',
        ...selectionArgs(selection),
      ]),
    )
  } catch (failure) {
    return String(failure)
  }
}

// Starts a new run like the run `id`. Resolves to the id of a run started without a terminal, or to
// null when it was handed to `startInteractive`. Throws with why, and starts nothing.
export async function restartRun(
  transport: Transport,
  storage: Pick<Storage, 'setItem' | 'removeItem'>,
  id: string,
  startInteractive: (
    pipeline: string,
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void,
): Promise<string | null> {
  const { pipeline, folder, input, name, selection } = await readStart(transport, id)
  // The pipeline may be gone, or take another input than it did.
  const checked = await transport.cli(
    'synapse-pipeline',
    ['check', pipeline, '--input', '-', ...selectionArgs(selection)],
    {
      stdin: JSON.stringify(input ?? null),
    },
  )
  if (checked.code !== 0) throw new Error(checkProblems(checked).join(' '))
  const interactive = (await whyNoTerminal(transport, pipeline, selection)) === null
  writeFolder(storage, pipeline, folder)
  if (interactive) {
    startInteractive(pipeline, input, folder, name, selection)
    return null
  }
  return (await transport.startRun(pipeline, input ?? null, folder, name, selection)).executionId
}
