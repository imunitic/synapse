import { describe, expect, it } from 'vitest'
import { agentCommand } from '../../generate.ts'
import type { SessionPlan } from '../../inject.ts'
import { noteCommand, streamText } from '../../note-agent.ts'
import { OPENCODE_PERMISSION, OPENCODE_READ_PERMISSION, modelArgs } from './launch.ts'

const plan: SessionPlan = {
  command: 'opencode',
  args: [],
  env: {},
  loaded: true,
  note: '',
}

const run = { system: 'RULES', prompt: 'ASK' }
const onLine = (): void => undefined
const event = (value: object) => JSON.stringify(value)

describe('modelArgs', () => {
  it('gives OpenCode the variant as part of the model', () => {
    expect(modelArgs('prov/model', 'high')).toEqual(['-m', 'prov/model#high'])
    expect(modelArgs('prov/model')).toEqual(['-m', 'prov/model'])
    expect(modelArgs()).toEqual([])
  })

  it('gives OpenCode nothing for a variant without a model', () => {
    expect(modelArgs(undefined, 'high')).toEqual([])
  })
})

describe('the session that answers', () => {
  it('denies OpenCode every tool that changes or reaches out', () => {
    const made = agentCommand({ ...run, harness: 'Opencode' })
    expect(made.args.at(-1)).toBe('RULES\n\nASK')
    expect(JSON.parse(made.env.OPENCODE_CONFIG_CONTENT ?? '')).toEqual({
      permission: { edit: 'deny', bash: 'deny', webfetch: 'deny', external_directory: 'deny' },
    })
  })

  it('has OpenCode print JSON events with --format json only when given a line handler', () => {
    const opencode = agentCommand({ ...run, harness: 'Opencode', onLine }).args
    const at = opencode.indexOf('--format')
    expect(opencode.slice(at, at + 2)).toEqual(['--format', 'json'])
    const plainOpencode = agentCommand({ ...run, harness: 'Opencode' }).args
    expect(plainOpencode).not.toContain('--format')
    expect(opencode.filter((_, i) => i !== at && i !== at + 1)).toEqual(plainOpencode)
  })

  it('is given the model, with the effort as its variant, before the prompt', () => {
    const model = agentCommand({ ...run, harness: 'Opencode', model: 'some/model' }).args
    expect(model.slice(0, 6)).toEqual([
      'run',
      '--standalone',
      '--auto',
      '--archived',
      '-m',
      'some/model',
    ])
    // The prompt is still the last argument, after the flag.
    expect(model.at(-1)).toContain('ASK')
    const both = agentCommand({
      ...run,
      harness: 'Opencode',
      model: 'prov/model',
      effort: 'high',
    }).args
    expect(both.slice(4, 6)).toEqual(['-m', 'prov/model#high'])
    expect(both.at(-1)).toContain('ASK')
    expect(agentCommand({ ...run, harness: 'Opencode' }).args).not.toContain('-m')
  })
})

describe('the headless session for a note', () => {
  it('holds OpenCode to the same: only the tag vocabulary may be edited', () => {
    const allowed = Object.entries(OPENCODE_PERMISSION.edit)
      .filter(([, action]) => action === 'allow')
      .map(([pattern]) => pattern)
    expect(allowed).toEqual([
      '~/.config/synapse/synapse-tag-vocabulary.conf',
      '~/.claude/synapse-tag-vocabulary.conf',
    ])
  })

  it('gives OpenCode the prompt as its message and holds it to the commands that are allowed', () => {
    const command = noteCommand('Opencode', plan, 'the prompt', ['/vault'])
    expect(command.stdin).toBe('')
    expect(command.args).toEqual(['run', '--standalone', '--auto', '--archived', 'the prompt'])
    const given = JSON.parse(command.env.OPENCODE_CONFIG_CONTENT ?? '{}') as {
      permission: typeof OPENCODE_PERMISSION
    }
    expect(given.permission.bash['*']).toBe('deny')
    expect(given.permission.bash['synapse *']).toBe('allow')
    expect(given.permission.bash['cat *']).toBe('allow')
    expect(given.permission.edit['*']).toBe('deny')
    expect(given.permission.webfetch).toBe('deny')
  })

  it('denies edits and all other commands in a read session', () => {
    const command = noteCommand('Opencode', plan, 'p', [], undefined, undefined, false, 'read')
    const given = JSON.parse(command.env.OPENCODE_CONFIG_CONTENT ?? '{}') as {
      permission: typeof OPENCODE_READ_PERMISSION
    }
    expect(given.permission).toEqual(OPENCODE_READ_PERMISSION)
    expect(given.permission.bash).toEqual({
      '*': 'deny',
      'synapse vault-search-text *': 'allow',
      'synapse vault-list*': 'allow',
      'synapse vault-read *': 'allow',
    })
    expect(given.permission.edit).toEqual({ '*': 'deny' })
    expect(given.permission.webfetch).toBe('deny')
  })

  it('is given the model, with the effort as its variant, before the prompt', () => {
    const model = noteCommand('Opencode', plan, 'the prompt', ['/v'], 'prov/model').args
    expect(model.slice(-3)).toEqual(['-m', 'prov/model', 'the prompt'])
    const both = noteCommand('Opencode', plan, 'the prompt', ['/v'], 'prov/model', 'high').args
    expect(both.slice(-3)).toEqual(['-m', 'prov/model#high', 'the prompt'])
    expect(noteCommand('Opencode', plan, 'p', ['/v']).args).not.toContain('-m')
  })

  it('prints JSON events with --format json only when streaming', () => {
    const opencode = noteCommand('Opencode', plan, 'p', ['/v'], undefined, undefined, true).args
    const at = opencode.indexOf('--format')
    expect(opencode.slice(at, at + 2)).toEqual(['--format', 'json'])
    const plainOpencode = noteCommand('Opencode', plan, 'p', ['/v']).args
    expect(plainOpencode).not.toContain('--format')
    expect(opencode.filter((_, i) => i !== at && i !== at + 1)).toEqual(plainOpencode)
  })
})

describe('the text of a stream', () => {
  it('is, for OpenCode, the text parts of the last message, joined', () => {
    const part = (messageID: string, text: string) =>
      event({ type: 'text', sessionID: 's', part: { messageID, text } })
    const transcript = [
      part('m1', 'earlier'),
      event({ type: 'tool_use', sessionID: 's', part: { messageID: 'm2', tool: 'bash' } }),
      part('m2', 'EDI'),
      part('m2', 'TED'),
      event({ type: 'step_finish', sessionID: 's', part: { messageID: 'm2' } }),
    ].join('\n')
    expect(streamText('Opencode', transcript)).toBe('EDITED')
    expect(streamText('Opencode', event({ type: 'step_finish' }))).toBe('')
  })
})
