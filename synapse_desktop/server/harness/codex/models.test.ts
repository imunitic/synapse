import { describe, expect, it } from 'vitest'
import { readModels } from '../../models.ts'
import type { RunProgram } from '../parts.ts'
import { codexCatalog } from './models.ts'

// What `codex debug models` renders, cut to what is read of it.
const CODEX_ANSWER = JSON.stringify({
  models: [
    {
      slug: 'gpt-b',
      display_name: 'GPT B',
      description: 'Second.',
      visibility: 'list',
      priority: 2,
    },
    {
      slug: 'gpt-a',
      display_name: 'GPT A',
      description: 'First.',
      visibility: 'list',
      priority: 1,
    },
    {
      slug: 'gpt-old',
      display_name: 'GPT Old',
      description: 'Old.',
      visibility: 'hide',
      priority: 3,
    },
    { slug: 'bad name', display_name: 'Bad', visibility: 'list', priority: 4 },
    { slug: 'gpt-c', visibility: 'list', priority: 5 },
  ],
})

describe('the models Codex lists', () => {
  it('are those it shows, in its own order, each with what it says of it', () => {
    const { models, note } = codexCatalog(CODEX_ANSWER)
    expect(models.map((m) => m.id)).toEqual(['gpt-a', 'gpt-b', 'gpt-c'])
    expect(models[0]?.detail).toBe('GPT A: First.')
    expect(models[2]?.detail).toBeNull()
    expect(note).toBe('Any model name can be typed as well.')
  })

  it('are none from what is not the catalog', () => {
    expect(codexCatalog('not json').models).toEqual([])
    expect(codexCatalog('{"other": 1}').models).toEqual([])
    expect(codexCatalog('{"models": []}').models).toEqual([])
  })
})

describe('listing the models of Codex', () => {
  it('asks for its catalogue', async () => {
    const calls: string[] = []
    const run: RunProgram = async (program, args) => {
      calls.push(`${program} ${args.join(' ')}`)
      return { code: 0, stdout: CODEX_ANSWER }
    }
    const catalog = await readModels('Codex', { run, env: {}, loginPath: async () => null })
    expect(calls).toEqual(['codex debug models'])
    expect(catalog.models).toHaveLength(3)
  })

  it('says what to do when they cannot be had', async () => {
    const failing: RunProgram = async () => ({ code: 127, stdout: '' })
    const deps = { run: failing, env: {}, loginPath: async () => null }
    expect((await readModels('Codex', deps)).note).toContain('Codex could not list its models.')
  })
})
