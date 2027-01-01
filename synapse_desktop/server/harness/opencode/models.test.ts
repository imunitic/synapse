import { describe, expect, it } from 'vitest'
import { readModels } from '../../models.ts'
import type { RunProgram } from '../parts.ts'
import { connectedProviders, opencodeCatalog, parseOpencodeModels } from './models.ts'

const MODELS = [
  'opencode/glm-5.3-flash-free',
  'openrouter/z-ai/glm-5.3-flash',
  'openrouter/~z-ai/glm-flash-latest',
  'anthropic/claude-sonnet',
].join('\n')

const AUTH = '\u001b[1mOpenRouter\u001b[0m  API key  stored\n'

describe('the models OpenCode lists', () => {
  it('are a line each, provider and model, without colours, blank lines or repeats', () => {
    expect(
      parseOpencodeModels(
        `\u001b[2mopencode/a\u001b[0m\n\nopenrouter/x/y\nopencode/a\nnot a model\nnoprovider\n/lead\ntrail/\n`,
      ),
    ).toEqual([
      { id: 'opencode/a', provider: 'opencode' },
      { id: 'openrouter/x/y', provider: 'openrouter' },
    ])
  })

  it('keep the characters models are named with, such as a tilde', () => {
    expect(parseOpencodeModels('openrouter/~z-ai/glm-flash-latest\n')[0]?.id).toBe(
      'openrouter/~z-ai/glm-flash-latest',
    )
  })
})

describe('the providers OpenCode is connected to', () => {
  it('are the names at the start of the lines of its list, as they are named in the models', () => {
    expect(connectedProviders(AUTH)).toEqual(new Set(['openrouter']))
    expect(
      connectedProviders('OpenCode Zen  OAuth  stored\nGitHub Copilot  OAuth  stored\n'),
    ).toEqual(new Set(['opencodezen', 'githubcopilot']))
  })

  it('are none for an empty list', () => {
    expect(connectedProviders('')).toEqual(new Set())
  })
})

describe('the catalog of OpenCode', () => {
  it('has the models of connected providers, and its own, as available, first', () => {
    const { models, note } = opencodeCatalog(MODELS, AUTH)
    expect(models.map((m) => [m.id, m.available])).toEqual([
      ['opencode/glm-5.3-flash-free', true],
      ['openrouter/z-ai/glm-5.3-flash', true],
      ['openrouter/~z-ai/glm-flash-latest', true],
      ['anthropic/claude-sonnet', false],
    ])
    expect(note).toBe(
      '3 of the 4 models are of providers that are connected; the others need a login first.',
    )
  })

  it('says nothing of providers when every model can be used', () => {
    expect(opencodeCatalog('opencode/a\n', '').note).toBeNull()
  })

  it('says when there is nothing listed', () => {
    expect(opencodeCatalog('', AUTH)).toEqual({
      models: [],
      readAt: null,
      note: 'OpenCode listed no models.',
    })
  })
})

describe('listing the models of OpenCode', () => {
  const answering =
    (models: string, auth: string, calls: string[] = []): RunProgram =>
    async (program, args) => {
      calls.push(`${program} ${args.join(' ')}`)
      return args[0] === 'models' ? { code: 0, stdout: models } : { code: 0, stdout: auth }
    }

  it('asks OpenCode for its models and its providers, by the PATH of the login shell', async () => {
    const calls: string[] = []
    const seen: (string | undefined)[] = []
    const brain: (string | undefined)[] = []
    const run: RunProgram = async (program, args, env) => {
      seen.push(env.PATH)
      brain.push(env.SYNAPSE_BRAIN)
      return answering(MODELS, AUTH, calls)(program, args, env)
    }
    const catalog = await readModels('Opencode', {
      run,
      env: { PATH: '/own' },
      loginPath: async () => '/login',
    })
    expect(catalog.models).toHaveLength(4)
    expect(calls.sort()).toEqual(['opencode auth list', 'opencode models'])
    expect(seen).toEqual(['/own:/login', '/own:/login'])
    // Reading the models is no session the brain should know of.
    expect(brain).toEqual(['off', 'off'])
  })

  it('has none, and says so, when OpenCode cannot list them', async () => {
    const failing: RunProgram = async () => ({ code: 127, stdout: '' })
    const catalog = await readModels('Opencode', {
      run: failing,
      env: {},
      loginPath: async () => null,
    })
    expect(catalog).toEqual({
      models: [],
      readAt: null,
      note: 'OpenCode could not list its models. Type a name instead.',
    })
    const working = await readModels('Opencode', {
      run: answering(MODELS, AUTH),
      env: {},
      loginPath: async () => null,
    })
    expect(working.models).toHaveLength(4)
  })

  it('lists them all when the list of providers cannot be had', async () => {
    const run: RunProgram = async (_p, args) =>
      args[0] === 'models' ? { code: 0, stdout: MODELS } : { code: 1, stdout: '' }
    const catalog = await readModels('Opencode', { run, env: {}, loginPath: async () => null })
    expect(catalog.models.filter((m) => m.available).map((m) => m.provider)).toEqual(['opencode'])
  })
})
