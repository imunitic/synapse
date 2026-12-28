import { describe, expect, it } from 'vitest'
import { DEVELOP_FEATURE_SHOW } from './fixtures.ts'
import { fallThrough, routesFrom } from './outcomes.ts'
import { guardLabel, outcomeOf, type PipelineDescription } from './pipelines.ts'

const develop = JSON.parse(DEVELOP_FEATURE_SHOW) as PipelineDescription

describe('outcomeOf', () => {
  it('reads the outcome an edge waits for', () => {
    expect(outcomeOf({ '==': [{ var: 'outcome' }, 'Done'] })).toBe('Done')
  })

  it('reads it from the one pattern that tests it', () => {
    const result = { variable: 'result' }
    const done = [result, { name: 'outcome' }, 'Done']
    expect(outcomeOf([done])).toBe('Done')
    expect(outcomeOf([done, [result, 'failing', 0]])).toBeNull()
    expect(outcomeOf([[result, { name: 'outcome' }, ['Done', 'Failed']]])).toBeNull()
    expect(outcomeOf([[result, { name: 'summary' }, 'Done']])).toBeNull()
    // In quotes it is a field of the result's data.
    expect(outcomeOf([[result, 'outcome', 'Done']])).toBeNull()
  })

  it('finds none in another rule or in no guard', () => {
    expect(outcomeOf({ '>': [{ var: 'data.failing' }, 0] })).toBeNull()
    expect(outcomeOf({ '==': [{ var: 'summary' }, 'Done'] })).toBeNull()
    expect(outcomeOf(null)).toBeNull()
  })

  it('keeps guardLabel as it was', () => {
    expect(guardLabel({ '==': [{ var: 'outcome' }, 'Done'] })).toBe('Done')
    expect(guardLabel(null)).toBeNull()
  })
})

describe('routesFrom', () => {
  it('lists the edges that leave a real step, with the outcome and the bound', () => {
    expect(routesFrom(develop, 'Review')).toEqual([
      {
        edgeIndex: 0,
        to: 'Develop',
        outcome: 'Changes_Requested',
        rule: null,
        maxIterations: 5,
        whileDecreasing: null,
        maxExtensions: null,
        ask: false,
      },
    ])
  })

  it('says which field an edge waits to see decrease', () => {
    const description = {
      ...develop,
      edges: [
        {
          index: 0,
          from: 'A',
          to: 'A',
          guard: null,
          max_iterations: null,
          while_decreasing: 'remaining',
        },
      ],
    }
    expect(routesFrom(description, 'A')).toMatchObject([{ whileDecreasing: 'remaining' }])
  })

  it('says how many more times an edge may be taken on a yes', () => {
    const description = {
      ...develop,
      edges: [
        { index: 0, from: 'A', to: 'B', guard: null, max_iterations: 5, max_extensions: 3 },
        {
          index: 1,
          from: 'A',
          to: 'A',
          guard: null,
          max_iterations: null,
          while_decreasing: 'remaining',
          max_extensions: 2,
        },
        { index: 2, from: 'A', to: 'End', guard: null, max_iterations: 1, max_extensions: null },
      ],
    }
    expect(routesFrom(description, 'A').map((route) => route.maxExtensions)).toEqual([3, 2, null])
  })

  it('says whether an interactive run asks before it takes an edge', () => {
    const description = {
      ...develop,
      edges: [
        { index: 0, from: 'A', to: 'End', guard: null, max_iterations: null, ask: true },
        { index: 1, from: 'A', to: 'B', guard: null, max_iterations: null },
      ],
    }
    expect(routesFrom(description, 'A').map((route) => route.ask)).toEqual([true, false])
  })

  it('lists nothing for a step that no edge leaves', () => {
    expect(routesFrom(develop, 'Develop')).toEqual([])
  })

  it('writes patterns as they stand in the file', () => {
    const guard = [[{ variable: 'result' }, 'failing', 2]]
    const description = {
      ...develop,
      edges: [{ index: 0, from: 'A', to: 'B', guard, max_iterations: null }],
    }
    expect(routesFrom(description, 'A')).toMatchObject([
      { outcome: null, rule: '[[:result, "failing", 2]]' },
    ])
  })

  it('keeps another rule as JSON, and an edge with no guard as neither', () => {
    const description = {
      ...develop,
      edges: [
        {
          index: 0,
          from: 'A',
          to: 'B',
          guard: { '>': [{ var: 'data.n' }, 1] },
          max_iterations: null,
        },
        { index: 1, from: 'A', to: 'End', guard: null, max_iterations: null },
      ],
    }
    expect(routesFrom(description, 'A')).toMatchObject([
      { outcome: null, rule: '{">":[{"var":"data.n"},1]}' },
      { outcome: null, rule: null, to: 'End' },
    ])
  })
})

describe('fallThrough', () => {
  it('is the next declared step, and null after the last', () => {
    expect(fallThrough(develop, 'Develop')).toBe('Test')
    expect(fallThrough(develop, 'Review')).toBeNull()
  })
})
