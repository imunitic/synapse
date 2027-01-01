import { describe, expect, it } from 'vitest'
import { readModels } from '../../models.ts'
import type { RunProgram } from '../parts.ts'
import { claudeCatalog, parseClaudeModels } from './models.ts'

// What `claude -p /model` answers, which takes no model to answer.
const CLAUDE_ANSWER =
  'Current model: `Sonnet 5.5`\nUsage: /model <name>. Available: sonnet, opus, haiku, fable, best, sonnet[1m], opus[1m], fable[1m], opusplan, default, or a full model ID.\n'

describe('the aliases of Claude Code', () => {
  it('are the names its /model command says it takes, and the model it is on', () => {
    expect(parseClaudeModels(CLAUDE_ANSWER)).toEqual({
      current: 'Sonnet 5.5',
      names: [
        'sonnet',
        'opus',
        'haiku',
        'fable',
        'best',
        'sonnet[1m]',
        'opus[1m]',
        'fable[1m]',
        'opusplan',
        'default',
      ],
    })
  })

  it('are none from an answer that does not list them', () => {
    expect(parseClaudeModels('Unknown command: /model')).toEqual({ current: null, names: [] })
    expect(parseClaudeModels('')).toEqual({ current: null, names: [] })
  })

  it('are a catalog that names the model it is on and says a full ID can be typed', () => {
    const catalog = claudeCatalog(CLAUDE_ANSWER)
    expect(catalog.models.map((m) => m.id)).toContain('sonnet[1m]')
    expect(catalog.models.every((m) => m.available && m.provider === null)).toBe(true)
    expect(catalog.note).toBe('It is on Sonnet 5.5 now. Any full model ID can be typed as well.')
  })
})

describe('listing the models of Claude Code', () => {
  it('asks its /model, with no session kept', async () => {
    const calls: string[] = []
    const run: RunProgram = async (program, args) => {
      calls.push(`${program} ${args.join(' ')}`)
      return { code: 0, stdout: CLAUDE_ANSWER }
    }
    const catalog = await readModels('Claude', { run, env: {}, loginPath: async () => null })
    expect(calls).toEqual(['claude -p /model --no-session-persistence'])
    expect(catalog.models).toHaveLength(10)
  })

  it('says what to do when they cannot be had', async () => {
    const failing: RunProgram = async () => ({ code: 127, stdout: '' })
    const deps = { env: {}, loginPath: async () => null }
    expect(await readModels('Claude', { ...deps, run: failing })).toEqual({
      models: [],
      readAt: null,
      note: 'Claude Code could not list its models. Type a name instead.',
    })
    const working: RunProgram = async () => ({ code: 0, stdout: CLAUDE_ANSWER })
    expect((await readModels('Claude', { ...deps, run: working })).models).toHaveLength(10)
  })
})
