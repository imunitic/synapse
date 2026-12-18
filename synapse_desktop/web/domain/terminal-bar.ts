// The figures of the bar under a terminal of the Terminals page, read from what the page already
// has: the lines of the harness's session it follows, the effort and model its source told, OSC 7
// from the shell, and the harnesses' limits from the `usage` topic. Pure: the time is always passed in.

import type { UsageEvent } from '../../shared/usage.ts'
import type { FollowedHarness } from './activity.ts'
import { percentNow } from './usage.ts'

export interface SessionFigures {
  harness: FollowedHarness
  model: string | null
  effort: string | null
  // Claude and Codex.
  tokens: number | null
  // OpenCode, in US dollars.
  spendUsd: number | null
}

// What the source of a Claude session told of how it was started.
export interface ConversationStart {
  effort: string | null
  model: string | null
}

type Json = Record<string, unknown>

function obj(value: unknown): Json | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as Json)
    : null
}

function str(value: unknown): string | null {
  return typeof value === 'string' && value !== '' ? value : null
}

function num(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null
}

// The lines that are JSON objects; the others are skipped.
function parsed(lines: readonly string[]): Json[] {
  const events: Json[] = []
  for (const line of lines) {
    try {
      const event = obj(JSON.parse(line))
      if (event !== null) events.push(event)
    } catch {
      // A line cut short or not JSON tells nothing.
    }
  }
  return events
}

// The aliases Claude Code takes for a model, as in `--model opus`.
const CLAUDE_ALIASES = new Set(['opus', 'sonnet', 'haiku', 'fable', 'opusplan', 'default'])
// `claude-opus-5-5` and `claude-opus-4`, the family before the version, and the older
// `claude-3-5-sonnet`, the version first; either may end in a date such as `-20250929`.
const FAMILY_FIRST = /^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?$/
const VERSION_FIRST = /^claude-(\d+)(?:-(\d{1,2}))?-([a-z]+)(?:-\d{8})?$/

function capitalised(word: string): string {
  return word.charAt(0).toUpperCase() + word.slice(1)
}

// A Claude model as Claude Code's own status line names it: `claude-opus-5-5` is `Opus 5.5`,
// `claude-3-5-sonnet-20241022` is `Sonnet 3.5`, `claude-opus-5-5[1m]` is `Opus 5.5 (1M)` and the
// alias `opus` is `Opus`. A name it does not know is shown as it is.
export function claudeModelName(model: string): string {
  const context = /^(.+)\[(\d+[km])\]$/i.exec(model)
  const id = context?.[1] ?? model
  const window = context?.[2] === undefined ? '' : ` (${context[2].toUpperCase()})`
  if (CLAUDE_ALIASES.has(id)) return `${capitalised(id)}${window}`
  const familyFirst = FAMILY_FIRST.exec(id)
  const versionFirst = familyFirst === null ? VERSION_FIRST.exec(id) : null
  const [family, major, minor] =
    familyFirst !== null
      ? [familyFirst[1], familyFirst[2], familyFirst[3]]
      : versionFirst !== null
        ? [versionFirst[3], versionFirst[1], versionFirst[2]]
        : []
  if (family === undefined || major === undefined) return model
  const version = minor === undefined ? major : `${major}.${minor}`
  return `${capitalised(family)} ${version}${window}`
}

// Claude writes one assistant line per content block, each with the same message id and usage,
// so a message's tokens are counted once. A line from Claude Code itself has the model
// `<synthetic>`, which is not the model of the session. The model is the newest one the lines
// name, which follows a `/model` switch, and until they name one the model the session was
// started with.
function claudeFigures(events: readonly Json[], start: ConversationStart): SessionFigures {
  let model: string | null = start.model
  let tokens: number | null = null
  const counted = new Set<string>()
  for (const event of events) {
    if (event.type !== 'assistant') continue
    const message = obj(event.message)
    if (message === null) continue
    const named = str(message.model)
    if (named !== null && named !== '<synthetic>') model = named
    const usage = obj(message.usage)
    if (usage === null) continue
    const id = str(message.id)
    if (id !== null) {
      if (counted.has(id)) continue
      counted.add(id)
    }
    tokens =
      (tokens ?? 0) +
      (num(usage.input_tokens) ?? 0) +
      (num(usage.cache_creation_input_tokens) ?? 0) +
      (num(usage.cache_read_input_tokens) ?? 0) +
      (num(usage.output_tokens) ?? 0)
  }
  return {
    harness: 'Claude',
    model: model === null ? null : claudeModelName(model),
    effort: start.effort,
    tokens,
    spendUsd: null,
  }
}

// Codex says its model and effort on each turn, and the session's tokens so far on each count.
function codexFigures(events: readonly Json[]): SessionFigures {
  let model: string | null = null
  let effort: string | null = null
  let tokens: number | null = null
  for (const event of events) {
    const payload = obj(event.payload)
    if (payload === null) continue
    if (event.type === 'turn_context') {
      model = str(payload.model) ?? model
      effort = str(payload.effort) ?? effort
    } else if (event.type === 'event_msg' && payload.type === 'token_count') {
      const total = num(obj(obj(payload.info)?.total_token_usage)?.total_tokens)
      if (total !== null) tokens = total
    }
  }
  return { harness: 'Codex', model, effort, tokens, spendUsd: null }
}

// An OpenCode message names its model as `{ id, providerID, variant }` in an export, or as
// `modelID` with `variant` beside it. A message that came again is counted as it came last.
function opencodeFigures(events: readonly Json[]): SessionFigures {
  const byId = new Map<string, Json>()
  const anonymous: Json[] = []
  for (const event of events) {
    const id = str(event.id)
    if (id === null) anonymous.push(event)
    else byId.set(id, event)
  }
  let model: string | null = null
  let effort: string | null = null
  let spendUsd: number | null = null
  for (const message of [...byId.values(), ...anonymous]) {
    if (message.type !== 'assistant' && message.role !== 'assistant') continue
    const named = obj(message.model)
    model = str(named?.id) ?? str(message.modelID) ?? model
    effort = str(message.variant) ?? str(named?.variant) ?? effort
    spendUsd = (spendUsd ?? 0) + (num(message.cost) ?? 0)
  }
  return { harness: 'Opencode', model, effort, tokens: null, spendUsd }
}

// What a harness's session shows in the bar: its model, its effort and what it has used. For
// Claude the effort is the one its source told, and so is the model until its lines name one;
// Codex and OpenCode say theirs in their lines.
export function sessionFigures(
  harness: FollowedHarness,
  lines: readonly string[],
  start: ConversationStart,
): SessionFigures {
  const events = parsed(lines)
  if (harness === 'Claude') return claudeFigures(events, start)
  return harness === 'Codex' ? codexFigures(events) : opencodeFigures(events)
}

// The folder of an OSC 7 sequence's data, `file://host/path` with the path percent-encoded,
// whatever the host is; null for anything else.
export function osc7Folder(data: string): string | null {
  let url: URL
  try {
    url = new URL(data)
  } catch {
    return null
  }
  if (url.protocol !== 'file:') return null
  try {
    const path = decodeURIComponent(url.pathname)
    return path === '' ? null : path
  } catch {
    return null
  }
}

export interface BarWindow {
  name: '5h' | 'week'
  percent: number
}

// The window names of Claude (`Current session`, `Current week (all models)`) and Codex (`5h`,
// `weekly`) as the bar shows them.
function windowName(name: string): BarWindow['name'] | null {
  if (name === 'Current session' || name === '5h') return '5h'
  if (name === 'Current week (all models)' || name === 'weekly') return 'week'
  return null
}

// The limits of a harness as the bar shows them, as whole percents. Nothing for a harness that
// has no figures, and nothing for OpenCode, whose reading is money and not a limit.
export function barUsage(
  event: UsageEvent | null,
  harness: FollowedHarness,
  now: Date,
): BarWindow[] {
  if (harness === 'Opencode') return []
  const reading = event?.readings.find((r) => r.harness === harness)
  if (reading === undefined || (reading.state !== 'ok' && reading.state !== 'stale')) return []
  const windows: BarWindow[] = []
  for (const window of reading.windows) {
    const name = windowName(window.name)
    if (name === null || windows.some((w) => w.name === name)) continue
    windows.push({ name, percent: Math.round(percentNow(window, now)) })
  }
  return windows
}

// `812`, `4.5k`, `340k`, `1.2M`, `25M`: one decimal below ten of the unit, none above.
export function tokensText(tokens: number): string {
  const scaled = (value: number, unit: string) => {
    const text = value < 10 ? (Math.round(value * 10) / 10).toFixed(1) : String(Math.round(value))
    return `${text.replace(/\.0$/, '')}${unit}`
  }
  if (tokens < 1000) return String(Math.round(tokens))
  if (tokens < 999_500) return scaled(tokens / 1000, 'k')
  return scaled(tokens / 1_000_000, 'M')
}
