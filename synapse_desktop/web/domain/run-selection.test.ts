import { describe, expect, it } from 'vitest'
import { CLAUDE_EFFORTS, CODEX_EFFORTS } from '../../shared/efforts.ts'
import {
  chooseHarness,
  chooseModel,
  noSelection,
  selectionFields,
  selectionOf,
  selectionProblem,
  selectionSummary,
} from './run-selection.ts'

describe('the fields of a run selection', () => {
  it('leave the model and effort disabled until a harness is chosen', () => {
    expect(selectionFields(noSelection)).toEqual({
      modelEnabled: false,
      effortEnabled: false,
      efforts: null,
    })
  })

  it('offer the efforts of Claude and Codex, and type an OpenCode variant', () => {
    expect(selectionFields(chooseHarness('Claude'))).toEqual({
      modelEnabled: true,
      effortEnabled: true,
      efforts: CLAUDE_EFFORTS,
    })
    expect(selectionFields(chooseHarness('Codex')).efforts).toBe(CODEX_EFFORTS)
    expect(selectionFields(chooseHarness('Opencode')).efforts).toBeNull()
  })

  it('give an OpenCode effort only to a model', () => {
    const bare = chooseHarness('Opencode')
    expect(selectionFields(bare).effortEnabled).toBe(false)
    expect(selectionFields(chooseModel(bare, 'prov/m')).effortEnabled).toBe(true)
    const typed = { ...chooseModel(bare, 'prov/m'), effort: 'high' }
    expect(chooseModel(typed, ' ').effort).toBe('')
    expect(chooseModel({ ...typed, harness: 'Claude' }, '').effort).toBe('high')
  })

  it('drop the model and effort of the harness before when another is chosen', () => {
    expect(chooseHarness('Codex')).toEqual({ harness: 'Codex', model: '', effort: '' })
    expect(chooseHarness(null)).toEqual(noSelection)
  })
})

describe('the selection of a draft', () => {
  it('is none without a harness, whatever else was typed', () => {
    expect(selectionOf({ harness: null, model: 'm', effort: 'high' })).toBeUndefined()
  })

  it('holds the harness alone, or with the trimmed model and effort that were typed', () => {
    expect(selectionOf(chooseHarness('Codex'))).toStrictEqual({ harness: 'Codex' })
    expect(selectionOf({ harness: 'Claude', model: ' opus ', effort: 'high' })).toStrictEqual({
      harness: 'Claude',
      model: 'opus',
      effort: 'high',
    })
  })

  it('refuses a model that is no model name, an effort a harness does not offer, and an OpenCode effort without a model', () => {
    expect(selectionProblem(noSelection)).toBeNull()
    expect(selectionProblem({ harness: 'Claude', model: 'opus', effort: 'max' })).toBeNull()
    expect(selectionProblem({ harness: 'Claude', model: '-x', effort: '' })).toMatch(/model name/)
    expect(selectionProblem({ harness: 'Claude', model: '', effort: 'ultra' })).toMatch(
      /does not offer effort 'ultra'/,
    )
    expect(selectionProblem({ harness: 'Codex', model: '', effort: 'ultra' })).toBeNull()
    expect(selectionProblem({ harness: 'Opencode', model: '', effort: 'fast' })).toMatch(
      /needs a model/,
    )
    expect(selectionProblem({ harness: 'Opencode', model: 'p/m', effort: 'fast' })).toBeNull()
  })
})

describe('selectionSummary', () => {
  const label = (harness: string) => `${harness} label`

  it('says the definitions decide while no harness is chosen', () => {
    expect(selectionSummary(noSelection, label)).toBe('as the definitions say')
  })

  it('names the harness, and the model and effort only when they are given', () => {
    expect(selectionSummary({ harness: 'Codex', model: ' ', effort: '' }, label)).toBe(
      'Codex label',
    )
    expect(selectionSummary({ harness: 'Codex', model: 'gpt-x', effort: 'high' }, label)).toBe(
      'Codex label · gpt-x · high',
    )
  })
})
