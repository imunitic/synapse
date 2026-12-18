import { describe, expect, it } from 'vitest'
import type { UsageEvent, UsageReading } from '../../shared/usage.ts'
import {
  barUsage,
  claudeModelName,
  osc7Folder,
  sessionFigures,
  tokensText,
} from './terminal-bar.ts'

const line = (value: unknown) => JSON.stringify(value)
const noStart = { effort: null, model: null }

function claudeLine(id: string, model: string, usage: Record<string, number> | null) {
  return line({
    type: 'assistant',
    message: { id, model, role: 'assistant', content: [], ...(usage === null ? {} : { usage }) },
  })
}

// An assistant message of `opencode session export --standalone` (1.x), its thinking shortened.
const opencodeMessage = {
  id: 'msg_2673dcd1a001QoP6wX0b8tmkkT',
  time: { created: 1797028433179, completed: 1797028435972 },
  type: 'assistant',
  agent: 'build',
  model: { id: 'big-pickle', providerID: 'opencode', variant: 'default' },
  content: [
    { type: 'reasoning', text: '**Replying with JSON**' },
    { type: 'text', text: '{"outcome":"Done","summary":"Blue","data":{}}' },
  ],
  finish: 'stop',
  cost: 0,
  tokens: { input: 4511, output: 25, reasoning: 15, cache: { read: 12288, write: 0 } },
}

describe('sessionFigures', () => {
  it('answers the later model of a Claude session that switched, and the effort it was given', () => {
    const figures = sessionFigures(
      'Claude',
      [
        line({ type: 'user', message: { role: 'user', content: 'hi' } }),
        claudeLine('m1', 'claude-sonnet-5-5', { input_tokens: 10, output_tokens: 5 }),
        claudeLine('m2', 'claude-opus-5-5', { input_tokens: 20, output_tokens: 5 }),
        claudeLine('m3', '<synthetic>', null),
      ],
      { effort: 'high', model: 'claude-haiku-5-5' },
    )
    expect(figures).toEqual({
      harness: 'Claude',
      model: 'Opus 5.5',
      effort: 'high',
      tokens: 40,
      spendUsd: null,
    })
  })

  it('answers the model a Claude session was started with until its lines name one', () => {
    const start = { effort: 'max', model: 'opus[1m]' }
    expect(sessionFigures('Claude', [], start)).toMatchObject({ model: 'Opus (1M)', effort: 'max' })
    const before = [line({ type: 'user', message: { role: 'user', content: 'hi' } })]
    expect(sessionFigures('Claude', before, start).model).toBe('Opus (1M)')
    const after = [...before, claudeLine('m1', 'claude-sonnet-5-5', { output_tokens: 1 })]
    expect(sessionFigures('Claude', after, start).model).toBe('Sonnet 5.5')
    expect(sessionFigures('Claude', [], noStart).model).toBeNull()
  })

  it('counts the usage of two Claude lines with one message id once, cache included', () => {
    const usage = {
      input_tokens: 3,
      cache_creation_input_tokens: 100,
      cache_read_input_tokens: 1000,
      output_tokens: 7,
    }
    const figures = sessionFigures(
      'Claude',
      [claudeLine('m1', 'claude-opus-5-5', usage), claudeLine('m1', 'claude-opus-5-5', usage)],
      noStart,
    )
    expect(figures.tokens).toBe(1110)
    expect(figures.effort).toBeNull()
  })

  it('answers the last turn_context of a Codex session and its last total', () => {
    const count = (total: number) =>
      line({
        type: 'event_msg',
        payload: { type: 'token_count', info: { total_token_usage: { total_tokens: total } } },
      })
    const figures = sessionFigures(
      'Codex',
      [
        line({ type: 'turn_context', payload: { model: 'gpt-5.4', effort: 'medium' } }),
        count(1200),
        line({ type: 'turn_context', payload: { model: 'gpt-5.5', effort: 'xhigh' } }),
        count(5400),
        line({ type: 'event_msg', payload: { type: 'token_count', info: null } }),
      ],
      { effort: 'ignored', model: 'ignored' },
    )
    expect(figures).toEqual({
      harness: 'Codex',
      model: 'gpt-5.5',
      effort: 'xhigh',
      tokens: 5400,
      spendUsd: null,
    })
  })

  it('reads the model and variant of a real OpenCode export, and sums its costs', () => {
    const figures = sessionFigures(
      'Opencode',
      [
        line({ id: 'u1', type: 'user', text: 'hi' }),
        line({ ...opencodeMessage, id: 'a1', cost: 0.25 }),
        line({ ...opencodeMessage, id: 'a2', cost: 0.5 }),
      ],
      noStart,
    )
    expect(figures).toEqual({
      harness: 'Opencode',
      model: 'big-pickle',
      effort: 'default',
      tokens: null,
      spendUsd: 0.75,
    })
  })

  it('counts an OpenCode message that was sent again once, as it came last', () => {
    const figures = sessionFigures(
      'Opencode',
      [
        line({ ...opencodeMessage, cost: 0.1 }),
        line({ ...opencodeMessage, cost: 0.4 }),
        line({ id: 'b', type: 'assistant', modelID: 'other', variant: 'high', cost: 1 }),
      ],
      noStart,
    )
    expect(figures.spendUsd).toBe(1.4)
    expect(figures.model).toBe('other')
    expect(figures.effort).toBe('high')
  })

  it('skips a broken line', () => {
    const figures = sessionFigures(
      'Claude',
      [
        '{"type":"assistant","mess',
        'not json',
        claudeLine('m1', 'claude-opus-5-5', { output_tokens: 9 }),
      ],
      noStart,
    )
    expect(figures.model).toBe('Opus 5.5')
    expect(figures.tokens).toBe(9)
  })

  it('has no figures for a session without lines', () => {
    expect(sessionFigures('Codex', [], noStart)).toEqual({
      harness: 'Codex',
      model: null,
      effort: null,
      tokens: null,
      spendUsd: null,
    })
  })
})

describe('claudeModelName', () => {
  it('names a model id by its family and version', () => {
    expect(claudeModelName('claude-opus-5-5')).toBe('Opus 5.5')
    expect(claudeModelName('claude-sonnet-5-5')).toBe('Sonnet 5.5')
    expect(claudeModelName('claude-haiku-5-5')).toBe('Haiku 5.5')
    expect(claudeModelName('claude-fable-5-2')).toBe('Fable 5.2')
  })

  it('drops a date', () => {
    expect(claudeModelName('claude-sonnet-4-5-20250929')).toBe('Sonnet 4.5')
    expect(claudeModelName('claude-opus-4-20250514')).toBe('Opus 4')
  })

  it('reads the older form with the version first', () => {
    expect(claudeModelName('claude-3-5-sonnet-20241022')).toBe('Sonnet 3.5')
  })

  it('names a context window after the model', () => {
    expect(claudeModelName('claude-opus-5-5[1m]')).toBe('Opus 5.5 (1M)')
    expect(claudeModelName('sonnet[1m]')).toBe('Sonnet (1M)')
  })

  it('capitalises an alias', () => {
    for (const [alias, name] of [
      ['opus', 'Opus'],
      ['sonnet', 'Sonnet'],
      ['haiku', 'Haiku'],
      ['fable', 'Fable'],
      ['opusplan', 'Opusplan'],
      ['default', 'Default'],
    ] as const) {
      expect(claudeModelName(alias)).toBe(name)
    }
  })

  it('leaves anything else as it is', () => {
    for (const model of ['gpt-5.5', 'big-pickle', 'claude', 'my-proxy-model', 'claude-opus-x']) {
      expect(claudeModelName(model)).toBe(model)
    }
  })
})

describe('osc7Folder', () => {
  it('decodes the path of a file URL, whatever its host', () => {
    expect(osc7Folder('file://host/Users/a%20b')).toBe('/Users/a b')
    expect(osc7Folder('file:///work/widget')).toBe('/work/widget')
  })

  it('answers null for anything else', () => {
    expect(osc7Folder('https://host/Users/a')).toBeNull()
    expect(osc7Folder('/Users/a')).toBeNull()
    expect(osc7Folder('')).toBeNull()
  })
})

describe('barUsage', () => {
  const now = new Date('2026-12-18T12:00:00Z')
  const reading = (over: Partial<UsageReading>): UsageReading => ({
    harness: 'Claude',
    kind: 'limit',
    windows: [],
    spend: null,
    observedAt: '2026-12-18T11:55:00Z',
    state: 'ok',
    reason: null,
    ...over,
  })
  const window = (name: string, percent: number, resetsAt: string | null = null) => ({
    name,
    percent,
    resetsAt,
    decides: true,
  })

  it('maps the window names of Claude and Codex', () => {
    const event: UsageEvent = {
      readings: [
        reading({
          windows: [
            window('Current session', 14.4),
            window('Current week (all models)', 74),
            window('Current week (Sonnet only)', 90),
          ],
        }),
        reading({
          harness: 'Codex',
          state: 'stale',
          windows: [window('5h', 3), window('weekly', 40, '2026-12-18T10:00:00Z')],
        }),
      ],
    }
    expect(barUsage(event, 'Claude', now)).toEqual([
      { name: '5h', percent: 14 },
      { name: 'week', percent: 74 },
    ])
    // A window that has reset since the reading counts as unused.
    expect(barUsage(event, 'Codex', now)).toEqual([
      { name: '5h', percent: 3 },
      { name: 'week', percent: 0 },
    ])
  })

  it('gives nothing for a reading without figures, for OpenCode, or without an event', () => {
    const event: UsageEvent = {
      readings: [
        reading({ state: 'not-signed-in', windows: [window('Current session', 50)] }),
        reading({ harness: 'Opencode', kind: 'spend', spend: { amount: 2, period: 'today' } }),
      ],
    }
    expect(barUsage(event, 'Claude', now)).toEqual([])
    expect(barUsage(event, 'Opencode', now)).toEqual([])
    expect(barUsage(event, 'Codex', now)).toEqual([])
    expect(barUsage(null, 'Claude', now)).toEqual([])
  })
})

describe('tokensText', () => {
  it('writes tokens short', () => {
    expect(tokensText(812)).toBe('812')
    expect(tokensText(4520)).toBe('4.5k')
    expect(tokensText(340_000)).toBe('340k')
    expect(tokensText(999_700)).toBe('1M')
    expect(tokensText(1_234_567)).toBe('1.2M')
    expect(tokensText(25_400_000)).toBe('25M')
  })
})
