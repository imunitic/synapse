// What a person chooses in the Run dialog for the harness, model and effort of a run, and what that
// allows. Pure, so the dialog only has to show it.

import { effortsOf, isEffortFor } from '../../shared/efforts.ts'
import { MODEL_NAME } from '../../shared/models.ts'
import type { Harness, RunSelection } from '../../shared/transport.ts'

// The choice as typed: no harness leaves everything to the definitions, and empty text is no choice.
export interface SelectionDraft {
  harness: Harness | null
  model: string
  effort: string
}

export const noSelection: SelectionDraft = { harness: null, model: '', effort: '' }

// What the fields of a draft offer.
export interface SelectionFields {
  // A model and an effort are only chosen for a harness.
  modelEnabled: boolean
  effortEnabled: boolean
  // The efforts to choose from; null when the effort is typed, as OpenCode's variant is.
  efforts: readonly string[] | null
}

// Which of the model and effort fields can be set, given the chosen harness.
export function selectionFields(draft: SelectionDraft): SelectionFields {
  if (draft.harness === null) return { modelEnabled: false, effortEnabled: false, efforts: null }
  return {
    modelEnabled: true,
    // An OpenCode variant belongs to a model.
    effortEnabled: draft.harness !== 'Opencode' || draft.model.trim() !== '',
    efforts: effortsOf(draft.harness),
  }
}

// The choice of another harness drops the model and effort, which belong to the first one.
export function chooseHarness(harness: Harness | null): SelectionDraft {
  return { ...noSelection, harness }
}

// An OpenCode effort that lost its model is dropped with it.
export function chooseModel(draft: SelectionDraft, model: string): SelectionDraft {
  const lost = draft.harness === 'Opencode' && model.trim() === ''
  return { ...draft, model, effort: lost ? '' : draft.effort }
}

// Why the draft cannot be started with, or null.
export function selectionProblem(draft: SelectionDraft): string | null {
  if (draft.harness === null) return null
  const model = draft.model.trim()
  if (model !== '' && !MODEL_NAME.test(model)) return `'${model}' is not a model name.`
  const effort = draft.effort.trim()
  if (effort === '') return null
  if (draft.harness === 'Opencode' && model === '') return 'An effort needs a model for OpenCode.'
  if (!isEffortFor(draft.harness, effort)) return `That harness does not offer effort '${effort}'.`
  return null
}

// The selection a draft stands for: none without a harness, and no model or effort left empty.
export function selectionOf(draft: SelectionDraft): RunSelection | undefined {
  if (draft.harness === null) return undefined
  const model = draft.model.trim()
  const effort = draft.effort.trim()
  return {
    harness: draft.harness,
    ...(model === '' ? {} : { model }),
    ...(effort === '' ? {} : { effort }),
  }
}

// What the folded line of the dialog says is chosen: the definitions, or the harness with its model
// and effort, each left out while it is the harness's default.
export function selectionSummary(
  draft: SelectionDraft,
  label: (harness: Harness) => string,
): string {
  if (draft.harness === null) return 'as the definitions say'
  return [label(draft.harness), draft.model.trim(), draft.effort.trim()]
    .filter((part) => part !== '')
    .join(' · ')
}
