import { describe, expect, it } from 'vitest'
import { modelSchema } from '../shared/calls.ts'
import { readModels } from './models.ts'

describe('a harness that lists no models', () => {
  it('is skipped: nothing is run, and a name can be typed', async () => {
    const ran: string[] = []
    const catalog = await readModels('Codex', {
      harnesses: [{ harness: 'Codex', label: 'Codex' }],
      run: async (program) => {
        ran.push(program)
        return { code: 0, stdout: '' }
      },
      loginPath: async () => {
        ran.push('the login shell')
        return null
      },
    })
    expect(ran).toEqual([])
    expect(catalog).toEqual({
      models: [],
      readAt: null,
      note: 'Codex could not list its models. Type a name instead.',
    })
  })
})

describe('the name of a model', () => {
  it('holds what the names of models are made of', () => {
    for (const name of [
      'sonnet',
      'gpt-5.6-terra',
      'opencode/glm-5.3-flash-free',
      'openrouter/z-ai/glm-5.3-flash',
      'openrouter/~z-ai/glm-flash-latest',
      'anthropic/claude-3.5:beta',
      'sonnet[1m]',
    ]) {
      expect(modelSchema.safeParse(name).success, name).toBe(true)
    }
  })

  it('cannot be taken for a flag, and holds no space, quote or shell character', () => {
    for (const name of [
      '--dangerously-skip-permissions',
      '-m',
      ' sonnet',
      'a b',
      'a;b',
      '[1m]',
      'a"b',
      '$(x)',
      '',
      'x'.repeat(201),
    ]) {
      expect(modelSchema.safeParse(name).success, name).toBe(false)
    }
  })
})
