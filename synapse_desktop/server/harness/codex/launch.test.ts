import { describe, expect, it } from 'vitest'
import { agentCommand } from '../../generate.ts'
import type { SessionPlan } from '../../inject.ts'
import { noteCommand, streamText } from '../../note-agent.ts'
import { modelArgs } from './launch.ts'

const plan: SessionPlan = {
  command: 'codex',
  args: [],
  env: {},
  loaded: true,
  note: '',
}

const run = { system: 'RULES', prompt: 'ASK' }
const onLine = (): void => undefined
const event = (value: object) => JSON.stringify(value)

describe('modelArgs', () => {
  it('gives Codex -m and model_reasoning_effort', () => {
    expect(modelArgs('gpt-x', 'xhigh')).toEqual([
      '-m',
      'gpt-x',
      '-c',
      'model_reasoning_effort="xhigh"',
    ])
    expect(modelArgs(undefined, 'xhigh')).toEqual(['-c', 'model_reasoning_effort="xhigh"'])
    expect(modelArgs()).toEqual([])
  })
})

describe('the session that answers', () => {
  it('puts the instructions before the prompt for Codex, in a read-only sandbox', () => {
    const made = agentCommand({ ...run, harness: 'Codex' })
    expect(made.args).toEqual(['exec', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only'])
    expect(made.stdin).toBe('RULES\n\nASK')
  })

  it('has Codex print JSON events after exec only when given a line handler', () => {
    const codex = agentCommand({ ...run, harness: 'Codex', onLine }).args
    expect(codex.slice(0, 2)).toEqual(['exec', '--json'])
    const plainCodex = agentCommand({ ...run, harness: 'Codex' }).args
    expect(plainCodex).not.toContain('--json')
    expect(codex.filter((arg) => arg !== '--json')).toEqual(plainCodex)
  })

  it('is given the model and the effort by their flags, and neither when there is none', () => {
    const args = agentCommand({ ...run, harness: 'Codex', model: 'gpt-x', effort: 'xhigh' }).args
    expect(args.slice(-4)).toEqual(['-m', 'gpt-x', '-c', 'model_reasoning_effort="xhigh"'])
    const none = agentCommand({ ...run, harness: 'Codex' }).args
    expect(none).not.toContain('-m')
    expect(none.join(' ')).not.toContain('model_reasoning_effort')
  })
})

describe('the headless session for a note', () => {
  it('gives Codex the prompt on standard input, its sandbox and the folders it may write in', () => {
    const command = noteCommand('Codex', plan, 'the prompt', ['/vault', '/cfg'])
    expect(command.stdin).toBe('the prompt')
    expect(command.args.slice(0, 3)).toEqual(['exec', '--ephemeral', '--skip-git-repo-check'])
    expect(command.args).toEqual(expect.arrayContaining(['-s', 'workspace-write']))
    // The sandbox never asks: a request would have nobody to answer it.
    expect(command.args).toContain('approval_policy="never"')
    const added = command.args.flatMap((arg, i) =>
      arg === '--add-dir' ? [command.args[i + 1]] : [],
    )
    expect(added).toEqual(['/vault', '/cfg'])
    expect(command.args.at(-1)).toBe('-')
    expect(command.args).not.toContain('danger-full-access')
  })

  it('is read-only with no added folders in a read session', () => {
    const command = noteCommand('Codex', plan, 'p', ['/vault'], undefined, undefined, false, 'read')
    expect(command.args).toEqual(expect.arrayContaining(['-s', 'read-only']))
    expect(command.args).not.toContain('workspace-write')
    expect(command.args).not.toContain('--add-dir')
  })

  it('is given the model and the effort before what ends the arguments', () => {
    const model = noteCommand('Codex', plan, 'p', ['/v'], 'gpt-x').args
    expect(model.slice(-3)).toEqual(['-m', 'gpt-x', '-'])
    const both = noteCommand('Codex', plan, 'p', ['/v'], 'gpt-x', 'xhigh').args
    expect(both.slice(-5)).toEqual(['-m', 'gpt-x', '-c', 'model_reasoning_effort="xhigh"', '-'])
    const none = noteCommand('Codex', plan, 'p', ['/v']).args
    expect(none).not.toContain('-m')
    expect(none.join(' ')).not.toContain('model_reasoning_effort')
  })

  it('prints JSON events after exec only when streaming', () => {
    const codex = noteCommand('Codex', plan, 'p', ['/v'], undefined, undefined, true).args
    expect(codex.slice(0, 2)).toEqual(['exec', '--json'])
    const plainCodex = noteCommand('Codex', plan, 'p', ['/v']).args
    expect(plainCodex).not.toContain('--json')
    expect(codex.filter((arg) => arg !== '--json')).toEqual(plainCodex)
  })
})

describe('the text of a stream', () => {
  it('is, for Codex, the text of the last completed agent message', () => {
    const transcript = [
      event({ type: 'thread.started', thread_id: 't' }),
      event({ type: 'item.completed', item: { id: 'i1', type: 'agent_message', text: 'first' } }),
      event({
        type: 'item.completed',
        item: { id: 'i2', type: 'command_execution', command: 'ls', exit_code: 0 },
      }),
      event({ type: 'item.completed', item: { id: 'i3', type: 'agent_message', text: 'EDITED' } }),
      event({ type: 'turn.completed', usage: { input_tokens: 1, output_tokens: 1 } }),
    ].join('\n')
    expect(streamText('Codex', transcript)).toBe('EDITED')
    expect(streamText('Codex', event({ type: 'thread.started' }))).toBe('')
  })
})
