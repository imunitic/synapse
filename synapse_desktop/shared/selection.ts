// A run's selection as the flags of `synapse-pipeline run`, `check` and `show`.

import type { RunSelection } from './transport.ts'

// The flags that choose the harness, model and effort of every step; none without a selection.
export function selectionArgs(selection: RunSelection | undefined): string[] {
  if (selection === undefined) return []
  return [
    '--harness',
    selection.harness.toLowerCase(),
    ...(selection.model === undefined ? [] : ['--model', selection.model]),
    ...(selection.effort === undefined ? [] : ['--effort', selection.effort]),
  ]
}
