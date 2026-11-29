import { describe, expect, it } from 'vitest'
import { DEVELOP_FEATURE_SHOW } from './fixtures.ts'
import { parseDescription, type PipelineDescription } from './pipelines.ts'
import { dataFieldsFor, fieldNamed, itemFields } from './step-data.ts'

const field = (name: string) => ({ name, type: 'string', required: true, description: `${name}.` })

function described(): PipelineDescription {
  const json = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: Record<string, unknown>[] }
  json.steps[2]!.data = { fields: [field('task_note')], checks: [] }
  json.steps[2]!.outcomes = [
    { word: 'Approved', meaning: 'Every requirement is met.', data: null },
    { word: 'Changes_Requested', meaning: 'Something is unmet.', data: [field('problems')] },
  ]
  const description = parseDescription(json)
  if (description === null) throw new Error('the fixture is not a description')
  return description
}

describe('dataFieldsFor', () => {
  it('lists step and outcome fields', () => {
    const description = described()
    const step = description.steps[2]!.name
    expect(dataFieldsFor(description, step, 'Changes_Requested').map((f) => f.name)).toEqual([
      'task_note',
      'problems',
    ])
  })

  it('an outcome without data adds nothing', () => {
    const description = described()
    const step = description.steps[2]!.name
    expect(dataFieldsFor(description, step, 'Approved').map((f) => f.name)).toEqual(['task_note'])
    expect(dataFieldsFor(description, step, 'Unknown_Word').map((f) => f.name)).toEqual([
      'task_note',
    ])
  })

  it('a step unknown to the description gives no fields', () => {
    expect(dataFieldsFor(described(), 'No_Such_Step', 'Approved')).toEqual([])
  })
})

describe('fieldNamed', () => {
  it('finds the declaration of a name', () => {
    const fields = [field('file'), field('line')]
    expect(fieldNamed(fields, 'line')?.description).toBe('line.')
  })

  it('finds nothing for an undeclared name', () => {
    expect(fieldNamed([field('file')], 'line')).toBeUndefined()
    expect(fieldNamed([], 'line')).toBeUndefined()
  })

  it('gives a declaration with an empty description as it is', () => {
    expect(fieldNamed([{ ...field('file'), description: '' }], 'file')?.description).toBe('')
  })

  it('takes the last declaration of a name, so the outcome counts over the step', () => {
    const description = described()
    const step = description.steps[2]!
    step.outcomes![1]!.data = [{ ...field('task_note'), description: 'Said by the outcome.' }]
    const fields = dataFieldsFor(description, step.name, 'Changes_Requested')
    expect(fieldNamed(fields, 'task_note')?.description).toBe('Said by the outcome.')
  })
})

describe('itemFields', () => {
  it('lists the fields of the items, at every depth', () => {
    const inner = { ...field('lines'), type: 'list', items: { fields: [field('from')] } }
    const outer = { ...field('findings'), type: 'list', items: { fields: [inner] } }
    expect(itemFields(outer)).toEqual([inner])
    expect(itemFields(fieldNamed(itemFields(outer), 'lines'))).toEqual([field('from')])
  })

  it('is empty for items given as a type name, no items and no field', () => {
    expect(itemFields({ ...field('files'), type: 'list', items: 'string' })).toEqual([])
    expect(itemFields(field('file'))).toEqual([])
    expect(itemFields(undefined)).toEqual([])
  })
})
