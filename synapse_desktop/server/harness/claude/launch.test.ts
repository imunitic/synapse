import { describe, expect, it } from 'vitest'
import { agentCommand } from '../../generate.ts'
import type { SessionPlan } from '../../inject.ts'
import { failureOf, noteCommand, streamText } from '../../note-agent.ts'
import { NOTE_TOOLS, READ_TOOLS, modelArgs } from './launch.ts'

const plan: SessionPlan = {
  command: 'claude',
  args: ['--add-dir', '/overlay', '--settings', '/settings.json'],
  env: {},
  loaded: true,
  note: '',
}

const run = { system: 'RULES', prompt: 'ASK' }
const onLine = (): void => undefined
const event = (value: object) => JSON.stringify(value)

describe('modelArgs', () => {
  it('gives Claude --model and --effort', () => {
    expect(modelArgs('opus', 'high')).toEqual(['--model', 'opus', '--effort', 'high'])
    expect(modelArgs(undefined, 'high')).toEqual(['--effort', 'high'])
    expect(modelArgs()).toEqual([])
  })
})

describe('the session that answers', () => {
  it('gives Claude the instructions as a system prompt and no tools', () => {
    const made = agentCommand({ ...run, harness: 'Claude' })
    expect(made.program).toBe('claude')
    expect(made.args).toEqual(
      expect.arrayContaining(['--tools', '', '--append-system-prompt', 'RULES']),
    )
    expect(made.stdin).toBe('ASK')
  })

  it('has Claude print stream-json, with --verbose, only when given a line handler', () => {
    const streaming = agentCommand({ ...run, harness: 'Claude', onLine }).args
    expect(streaming).toEqual(
      expect.arrayContaining(['--output-format', 'stream-json', '--verbose']),
    )
    const plain = agentCommand({ ...run, harness: 'Claude' }).args
    expect(plain).toEqual(expect.arrayContaining(['--output-format', 'text']))
    expect(plain).not.toContain('--verbose')
  })

  it('is given the model and the effort by their flags, and neither when there is none', () => {
    const args = agentCommand({ ...run, harness: 'Claude', model: 'opus', effort: 'high' }).args
    expect(args.slice(-4)).toEqual(['--model', 'opus', '--effort', 'high'])
    const none = agentCommand({ ...run, harness: 'Claude' }).args
    expect(none).not.toContain('--model')
    expect(none).not.toContain('--effort')
  })
})

describe('the headless session for a note', () => {
  it('reads the prompt from standard input, refuses what is not allowed and loads Synapse', () => {
    const command = noteCommand('Claude', plan, 'the prompt', ['/vault'])
    expect(command.stdin).toBe('the prompt')
    expect(command.args).toEqual(
      expect.arrayContaining(['-p', '--permission-mode', 'dontAsk', '--no-session-persistence']),
    )
    expect(command.args.slice(-4)).toEqual([
      '--add-dir',
      '/overlay',
      '--settings',
      '/settings.json',
    ])
    // The tools are one argument, so that no flag can be taken into them.
    const at = command.args.indexOf('--allowedTools')
    expect(command.args[at + 1]).toBe(NOTE_TOOLS)
  })

  it('may also read the Synapse package folder when it is loaded for the session', () => {
    const loaded: SessionPlan = { ...plan, env: { SYNAPSE_CONTENT_ROOT: '/pkg/synapse' } }
    const command = noteCommand('Claude', loaded, 'p', [])
    const at = command.args.indexOf('--allowedTools')
    expect(command.args[at + 1]).toBe(`${NOTE_TOOLS},Read(/pkg/synapse/**)`)
  })

  it('allows the skills, the Synapse program and reading the lists the skills keep, and no shell', () => {
    const tools = NOTE_TOOLS.split(',')
    expect(tools).toContain('Skill')
    expect(tools).toContain('Bash(synapse *)')
    expect(tools).toContain('Read(~/.config/synapse/**)')
    expect(tools.some((tool) => tool === 'Bash' || tool === 'Write')).toBe(false)
  })

  it('lets a session add to the tag vocabulary and to no other list, the projects list included, and edit the files of its own folder', () => {
    const edits = NOTE_TOOLS.split(',').filter((tool) => tool.startsWith('Edit('))
    expect(edits).toEqual([
      'Edit(~/.config/synapse/synapse-tag-vocabulary.conf)',
      'Edit(~/.claude/synapse-tag-vocabulary.conf)',
      // Relative to the session's folder, which is empty and its own.
      'Edit(./**)',
    ])
    expect(edits.some((edit) => edit.includes('projects'))).toBe(false)
    // The only pattern that reaches files is the one inside the session's own folder.
    expect(edits.filter((edit) => edit.includes('**'))).toEqual(['Edit(./**)'])
  })

  it('may only read and search the vault in a read session', () => {
    const loaded: SessionPlan = { ...plan, env: { SYNAPSE_CONTENT_ROOT: '/pkg/synapse' } }
    const command = noteCommand('Claude', loaded, 'p', [], undefined, undefined, false, 'read')
    const at = command.args.indexOf('--allowedTools')
    expect(command.args[at + 1]).toBe(READ_TOOLS)
    expect(READ_TOOLS.split(',')).toEqual([
      'Bash(synapse vault-search-text *)',
      'Bash(synapse vault-list)',
      'Bash(synapse vault-list *)',
      'Bash(synapse vault-read *)',
    ])
    expect(command.args.join(' ')).not.toMatch(/Skill|Read\(|Edit\(/)
    expect(command.args).toEqual(expect.arrayContaining(['--permission-mode', 'dontAsk']))
  })

  it('is given the model and the effort before what ends the arguments', () => {
    const model = noteCommand('Claude', plan, 'p', ['/v'], 'sonnet').args
    expect(model.slice(-2)).toEqual(['--model', 'sonnet'])
    const both = noteCommand('Claude', plan, 'p', ['/v'], 'sonnet', 'high').args
    expect(both.slice(-4)).toEqual(['--model', 'sonnet', '--effort', 'high'])
    const none = noteCommand('Claude', plan, 'p', ['/v']).args
    expect(none).not.toContain('--model')
    expect(none).not.toContain('--effort')
  })

  it('prints stream-json events and keeps every other flag', () => {
    const plain = noteCommand('Claude', plan, 'p', ['/v']).args
    const streamed = noteCommand('Claude', plan, 'p', ['/v'], undefined, undefined, true).args
    const at = streamed.indexOf('--output-format')
    expect(streamed.slice(at, at + 3)).toEqual(['--output-format', 'stream-json', '--verbose'])
    expect(streamed).not.toContain('text')
    expect(streamed).toContain('--no-session-persistence')
    const without = (args: string[]) =>
      args.filter((arg) => !['text', 'stream-json', '--verbose'].includes(arg))
    expect(without(streamed)).toEqual(without(plain))
    expect(plain).toContain('text')
    expect(plain).not.toContain('--verbose')
  })
})

describe('the text of a stream', () => {
  it('is the text of the last result event', () => {
    const transcript = [
      event({ type: 'system', subtype: 'init' }),
      event({ type: 'assistant', message: { content: [] } }),
      event({ type: 'result', result: 'first' }),
      event({ type: 'result', result: 'EDITED' }),
    ].join('\n')
    expect(streamText('Claude', transcript)).toBe('EDITED')
  })

  it('is empty without a result event', () => {
    expect(streamText('Claude', event({ type: 'assistant' }))).toBe('')
    expect(streamText('Claude', '')).toBe('')
  })

  it('keeps the reason of a failed run readable', () => {
    const transcript = `${event({ type: 'assistant' })}\n${event({ type: 'result', result: 'tried\nFAILED: no such note' })}\n`
    expect(failureOf(streamText('Claude', transcript))).toBe('no such note')
  })

  it('skips lines that are not JSON', () => {
    expect(streamText('Claude', `oops\n${event({ type: 'result', result: 'ok' })}\n{broken`)).toBe(
      'ok',
    )
    expect(streamText('Claude', 'plain\ntext')).toBe('')
  })
})
