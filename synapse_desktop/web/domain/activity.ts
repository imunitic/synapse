// What an agent did in a session, read from the transcript its harness wrote:
// one JSON event per line, in a form that is each harness's own. Every reader
// gives the same list of actions.

import type { RunEvent } from './executions.ts'
import { withoutContinuedStarts } from './progress.ts'

// `thinking` comes only from a conversation that is followed as it goes, not
// from what a step's session printed; `prompt` comes from it too, and from the
// answer a person gave a step that asked.
export type ActionKind =
  | 'read'
  | 'write'
  | 'edit'
  | 'command'
  | 'search'
  | 'message'
  | 'prompt'
  | 'thinking'
  | 'other'
  | 'error'

// How the kinds of action are named where they can be chosen, in the order they are shown.
export const KIND_ORDER: readonly ActionKind[] = [
  'prompt',
  'message',
  'thinking',
  'read',
  'edit',
  'write',
  'command',
  'search',
  'error',
  'other',
]

export const KIND_NAMES: Record<ActionKind, string> = {
  prompt: 'Prompts',
  message: 'Messages',
  thinking: 'Thinking',
  read: 'Reads',
  edit: 'Edits',
  write: 'Writes',
  command: 'Commands',
  search: 'Searches',
  error: 'Errors',
  other: 'Other',
}

// How many actions of each kind there are, for the kinds there are any of, in KIND_ORDER.
export function kindCounts(actions: readonly Action[]): { kind: ActionKind; count: number }[] {
  const counts = new Map<ActionKind, number>()
  for (const action of actions) counts.set(action.kind, (counts.get(action.kind) ?? 0) + 1)
  return KIND_ORDER.flatMap((kind) => {
    const count = counts.get(kind) ?? 0
    return count === 0 ? [] : [{ kind, count }]
  })
}

// Whether two paths name the same file: the same, or one the end of the other at a folder, as a
// harness may name a file by its whole path or from the folder it works in.
export function samePath(a: string, b: string): boolean {
  return a === b || a.endsWith(`/${b}`) || b.endsWith(`/${a}`)
}

// The actions done to one file: its reads, edits and writes, in order.
export function actionsOnFile(actions: readonly Action[], path: string): Action[] {
  return actions.filter((a) => a.target !== null && samePath(a.target, path))
}

// One thing the agent of a session did, as a row of the activity.
export interface Action {
  kind: ActionKind
  // What was done, in a word or two: "Read", "Ran", "Edited".
  title: string
  // The file, the command or the pattern it was done to.
  target: string | null
  // What came of it: output, a diff, the text of a message.
  detail: string | null
  status: 'ok' | 'failed' | 'pending'
}

// A file the session added, changed or removed.
export interface FileChange {
  path: string
  change: 'add' | 'update' | 'delete'
}

// What the session used; null for a figure its harness does not report.
export interface SessionStats {
  costUsd: number | null
  inputTokens: number | null
  outputTokens: number | null
  turns: number | null
  durationMs: number | null
}

// The harness a transcript comes from, as far as its events tell.
export type SessionHarness = 'Claude' | 'Codex' | 'Opencode' | 'unknown'

// What a session's transcript says happened.
export interface Activity {
  harness: SessionHarness
  actions: Action[]
  changes: FileChange[]
  stats: SessionStats
}

type Json = Record<string, unknown>

function obj(value: unknown): Json | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as Json)
    : null
}

function str(value: unknown): string | null {
  return typeof value === 'string' ? value : null
}

function num(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null
}

function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : []
}

function emptyStats(): SessionStats {
  return { costUsd: null, inputTokens: null, outputTokens: null, turns: null, durationMs: null }
}

// A line-by-line diff of two texts: what was there marked `-`, what is there
// now marked `+`. It does not look for what stayed the same.
export function replacementDiff(before: string, after: string): string {
  // The newline that ends the last line does not start another.
  const marked = (text: string, mark: string) =>
    text === ''
      ? []
      : text
          .replace(/\n$/, '')
          .split('\n')
          .map((l) => `${mark}${l}`)
  return [...marked(before, '-'), ...marked(after, '+')].join('\n')
}

// The folder that all the paths are in, so that they can be shown without it.
export function commonFolder(paths: readonly string[]): string {
  const absolute = paths.filter((p) => p.startsWith('/'))
  const first = absolute[0]
  if (first === undefined) return ''
  let folder = first.split('/').slice(0, -1)
  for (const path of absolute.slice(1)) {
    const parts = path.split('/').slice(0, -1)
    let shared = 0
    while (shared < folder.length && shared < parts.length && folder[shared] === parts[shared])
      shared++
    folder = folder.slice(0, shared)
  }
  return folder.join('/')
}

// A path as it is shown: without the folder the whole session worked in.
export function shownPath(path: string, folder: string): string {
  return folder !== '' && path.startsWith(`${folder}/`) ? path.slice(folder.length + 1) : path
}

// A command as its row shows it: without a first `cd` into the folder the session worked in, or
// one above it, which only says where the command ran. The opened row shows the whole command.
export function shownCommand(command: string, folder: string): string {
  if (folder === '') return command
  const found = /^cd\s+(?:"([^"]+)"|'([^']+)'|(\S+))\s*(?:&&|;)\s*/.exec(command)
  if (found === null) return command
  const dir = (found[1] ?? found[2] ?? found[3] ?? '').replace(/\/+$/, '')
  const rest = command.slice(found[0].length)
  if (dir === '' || rest === '') return command
  return folder === dir || folder.startsWith(`${dir}/`) ? rest : command
}

// A patch in the form Claude gives it: hunks of lines that start with ` `,
// `+` or `-`.
function patchText(patch: unknown): string | null {
  const hunks = list(patch)
    .map(obj)
    .filter((h): h is Json => h !== null)
  if (hunks.length === 0) return null
  return hunks
    .map((h) => {
      const head = `@@ -${num(h.oldStart) ?? 0},${num(h.oldLines) ?? 0} +${num(h.newStart) ?? 0},${num(h.newLines) ?? 0} @@`
      return [head, ...list(h.lines).filter((l): l is string => typeof l === 'string')].join('\n')
    })
    .join('\n')
}

// Whether a message is the result a step reports, which the run shows as its
// outcome.
function isResultEnvelope(text: string): boolean {
  try {
    const parsed = obj(JSON.parse(text))
    return parsed !== null && typeof parsed.outcome === 'string'
  } catch {
    return false
  }
}

// What a message says. A step that asks a person writes its question as `{"question": "..."}`;
// that is shown as the question itself, the way the run page shows it.
function saidText(text: string): string {
  try {
    const parsed = obj(JSON.parse(text))
    if (parsed === null || Object.keys(parsed).length !== 1) return text
    return str(parsed.question) ?? text
  } catch {
    return text
  }
}

function lines(text: string): Json[] {
  const found: Json[] = []
  for (const line of text.split('\n')) {
    if (line.trim() === '') continue
    try {
      const parsed = obj(JSON.parse(line))
      if (parsed !== null) found.push(parsed)
    } catch {
      // A line that is not JSON says nothing about the session.
    }
  }
  return found
}

// Tells which harness wrote these events from the shape of the first one it knows.
export function harnessOf(events: readonly Json[]): SessionHarness {
  for (const event of events) {
    const type = str(event.type) ?? ''
    if (type === 'thread.started' || type === 'turn.started' || type.startsWith('item.'))
      return 'Codex'
    if (str(event.sessionID) !== null && obj(event.part) !== null) return 'Opencode'
    if (['system', 'assistant', 'user', 'result', 'rate_limit_event'].includes(type))
      return 'Claude'
  }
  return 'unknown'
}

// The line the engine writes into a step's transcript before the process that
// continues the session: a person's answer, as the person's message, or what the
// run itself told the session, such as that a used-up quota has reset. Null for
// any other line.
function continuedWith(event: Json): Action | null {
  const type = str(event.type)
  const detail = str(event.text) ?? ''
  if (type === 'synapse.answer')
    return { kind: 'prompt', title: 'You', target: null, detail, status: 'ok' }
  if (type === 'synapse.message')
    return { kind: 'message', title: 'The run', target: null, detail, status: 'ok' }
  return null
}

// ---- Claude

const CLAUDE_KINDS: Record<string, { kind: ActionKind; title: string; field: string }> = {
  Read: { kind: 'read', title: 'Read', field: 'file_path' },
  Write: { kind: 'write', title: 'Wrote', field: 'file_path' },
  Edit: { kind: 'edit', title: 'Edited', field: 'file_path' },
  MultiEdit: { kind: 'edit', title: 'Edited', field: 'file_path' },
  NotebookEdit: { kind: 'edit', title: 'Edited', field: 'notebook_path' },
  Bash: { kind: 'command', title: 'Ran', field: 'command' },
  Grep: { kind: 'search', title: 'Searched', field: 'pattern' },
  Glob: { kind: 'search', title: 'Listed', field: 'pattern' },
}

// The tool that returns a step's result is how Claude reports it; the run shows
// it as the outcome.
const CLAUDE_HIDDEN = new Set(['StructuredOutput'])

function toolOutput(content: unknown): string | null {
  if (typeof content === 'string') return content
  const parts = list(content)
    .map(obj)
    .map((p) => str(p?.text))
    .filter((t): t is string => t !== null)
  return parts.length > 0 ? parts.join('\n') : null
}

// What a person typed, in the content of a user line that holds no tool result;
// null when it holds none.
function promptText(content: unknown): string | null {
  if (typeof content === 'string') return content.trim() === '' ? null : content
  const parts = list(content).map(obj)
  if (parts.some((p) => p?.type === 'tool_result')) return null
  const texts = parts
    .map((p) => (p?.type === 'text' ? str(p.text) : null))
    .filter((t) => t !== null)
  const text = texts.join('\n')
  return text.trim() === '' ? null : text
}

// `conversation`: the lines are those of a session file, which also holds what
// the person typed and what the model thought, and writes the result of a tool
// as `toolUseResult`.
function readClaude(events: readonly Json[], conversation = false): Activity {
  const actions: Action[] = []
  const changes: FileChange[] = []
  const stats = emptyStats()
  const byId = new Map<string, { action: Action; input: Json; name: string }>()

  for (const event of events) {
    const type = str(event.type)
    const continued = continuedWith(event)
    if (continued !== null) {
      actions.push(continued)
      continue
    }
    // A subagent's own lines, and the context the harness adds, are not the conversation.
    if (conversation && (event.isSidechain === true || event.isMeta === true)) continue
    const content = list(obj(event.message)?.content).map(obj)
    if (type === 'assistant') {
      for (const part of content) {
        if (part === null) continue
        if (conversation && part.type === 'thinking') {
          const thought = str(part.thinking) ?? ''
          if (thought.trim() !== '') {
            actions.push({
              kind: 'thinking',
              title: 'Thought',
              target: null,
              detail: thought,
              status: 'ok',
            })
          }
        } else if (part.type === 'text') {
          const text = str(part.text) ?? ''
          if (text.trim() !== '' && !isResultEnvelope(text)) {
            actions.push({
              kind: 'message',
              title: 'Said',
              target: null,
              detail: saidText(text),
              status: 'ok',
            })
          }
        } else if (part.type === 'tool_use') {
          const name = str(part.name) ?? 'tool'
          if (CLAUDE_HIDDEN.has(name)) continue
          const input = obj(part.input) ?? {}
          const known = CLAUDE_KINDS[name]
          const action: Action = {
            kind: known?.kind ?? 'other',
            title: known?.title ?? name,
            target: known === undefined ? shortJson(input) : str(input[known.field]),
            detail: null,
            status: 'pending',
          }
          actions.push(action)
          const id = str(part.id)
          if (id !== null) byId.set(id, { action, input, name })
        }
      }
    } else if (type === 'user') {
      const outcome = obj(event.tool_use_result) ?? obj(event.toolUseResult)
      if (conversation) {
        const said = promptText(obj(event.message)?.content)
        if (said !== null) {
          actions.push({ kind: 'prompt', title: 'You', target: null, detail: said, status: 'ok' })
        }
      }
      for (const part of content) {
        if (part === null || part.type !== 'tool_result') continue
        const found = byId.get(str(part.tool_use_id) ?? '')
        if (found === undefined) continue
        const { action, input } = found
        action.status = part.is_error === true ? 'failed' : 'ok'
        const output = toolOutput(part.content)
        if (action.kind === 'edit' || action.kind === 'write') {
          const created = outcome?.type === 'create'
          action.detail =
            patchText(outcome?.structuredPatch) ??
            (created
              ? replacementDiff('', str(input.content) ?? str(outcome?.content) ?? '')
              : replacementDiff(str(input.old_string) ?? '', str(input.new_string) ?? ''))
          if (action.status === 'ok' && action.target !== null) {
            changes.push({ path: action.target, change: created ? 'add' : 'update' })
          }
        } else if (action.kind === 'read') {
          action.detail = null
        } else {
          action.detail = output
        }
        if (action.status === 'failed') action.detail = output
      }
    } else if (type === 'result') {
      stats.costUsd = num(event.total_cost_usd)
      stats.turns = num(event.num_turns)
      stats.durationMs = num(event.duration_ms)
      const usage = obj(event.usage)
      if (usage !== null) {
        stats.inputTokens =
          (num(usage.input_tokens) ?? 0) +
          (num(usage.cache_creation_input_tokens) ?? 0) +
          (num(usage.cache_read_input_tokens) ?? 0)
        stats.outputTokens = num(usage.output_tokens)
      }
      if (event.is_error === true) {
        actions.push({
          kind: 'error',
          title: 'Failed',
          target: null,
          detail: str(event.result) ?? str(event.subtype),
          status: 'failed',
        })
      }
    }
  }
  return { harness: 'Claude', actions, changes: dedupe(changes), stats }
}

// ---- Codex

// The command inside the shell Codex runs it through: `/bin/zsh -lc "ls -la"`,
// or `/bin/zsh -lc ls` when it needs no quotes.
export function unwrapShell(command: string): string {
  const match = /^\S*(?:sh|bash|zsh)\s+-l?c\s+([\s\S]+)$/.exec(command.trim())
  const inner = match?.[1]
  if (inner === undefined) return command
  const quote = inner[0]
  if ((quote === '"' || quote === "'") && inner.length > 1 && inner.endsWith(quote)) {
    const body = inner.slice(1, -1)
    return quote === '"' ? body.replace(/\\(["\\$`])/g, '$1') : body
  }
  return inner
}

function readCodex(events: readonly Json[]): Activity {
  const actions: Action[] = []
  const changes: FileChange[] = []
  const stats = emptyStats()
  const byId = new Map<string, Action>()

  for (const event of events) {
    const type = str(event.type)
    const item = obj(event.item)
    const continued = continuedWith(event)
    if (continued !== null) {
      actions.push(continued)
      continue
    }
    if ((type === 'item.started' || type === 'item.completed') && item !== null) {
      const id = str(item.id) ?? ''
      const finished = type === 'item.completed'
      const kind = str(item.type)
      if (kind === 'agent_message') {
        const text = str(item.text) ?? ''
        if (finished && text.trim() !== '' && !isResultEnvelope(text)) {
          actions.push({
            kind: 'message',
            title: 'Said',
            target: null,
            detail: saidText(text),
            status: 'ok',
          })
        }
      } else if (kind === 'command_execution') {
        let action = byId.get(id)
        if (action === undefined) {
          action = {
            kind: 'command',
            title: 'Ran',
            target: unwrapShell(str(item.command) ?? ''),
            detail: null,
            status: 'pending',
          }
          byId.set(id, action)
          actions.push(action)
        }
        if (finished) {
          const code = num(item.exit_code)
          action.status = code === null || code === 0 ? 'ok' : 'failed'
          action.detail = str(item.aggregated_output)
        }
      } else if (kind === 'file_change' && finished) {
        for (const change of list(item.changes).map(obj)) {
          const path = str(change?.path)
          if (path === null) continue
          const how = str(change?.kind)
          const mapped = how === 'add' ? 'add' : how === 'delete' ? 'delete' : 'update'
          actions.push({
            kind: mapped === 'add' ? 'write' : 'edit',
            title: mapped === 'add' ? 'Wrote' : mapped === 'delete' ? 'Deleted' : 'Edited',
            target: path,
            detail: null,
            status: str(item.status) === 'failed' ? 'failed' : 'ok',
          })
          changes.push({ path, change: mapped })
        }
      } else if (finished && kind !== null && kind !== 'reasoning') {
        actions.push({
          kind: 'other',
          title: kind,
          target: null,
          detail: shortJson(item),
          status: 'ok',
        })
      }
    } else if (type === 'turn.completed') {
      const usage = obj(event.usage)
      stats.inputTokens = (stats.inputTokens ?? 0) + (num(usage?.input_tokens) ?? 0)
      stats.outputTokens = (stats.outputTokens ?? 0) + (num(usage?.output_tokens) ?? 0)
    } else if (type === 'turn.failed' || type === 'error') {
      const message = str(obj(event.error)?.message) ?? str(event.message)
      actions.push({
        kind: 'error',
        title: 'Failed',
        target: null,
        detail: message,
        status: 'failed',
      })
    }
  }
  return { harness: 'Codex', actions, changes: dedupe(changes), stats }
}

// ---- OpenCode

const OPENCODE_KINDS: Record<string, { kind: ActionKind; title: string; fields: string[] }> = {
  read: { kind: 'read', title: 'Read', fields: ['path', 'filePath'] },
  write: { kind: 'write', title: 'Wrote', fields: ['path', 'filePath'] },
  edit: { kind: 'edit', title: 'Edited', fields: ['path', 'filePath'] },
  patch: { kind: 'edit', title: 'Edited', fields: ['path', 'filePath'] },
  shell: { kind: 'command', title: 'Ran', fields: ['command'] },
  bash: { kind: 'command', title: 'Ran', fields: ['command'] },
  grep: { kind: 'search', title: 'Searched', fields: ['pattern'] },
  glob: { kind: 'search', title: 'Listed', fields: ['pattern'] },
}

function firstString(input: Json, fields: readonly string[]): string | null {
  for (const field of fields) {
    const value = str(input[field])
    if (value !== null) return value
  }
  return null
}

// What an OpenCode tool call did. `state` is its status and input; `output` is what it
// printed, which the two forms of OpenCode's record keep in different places.
function opencodeAction(name: string, state: Json, output: string | null): Action {
  const input = obj(state.input) ?? {}
  const known = OPENCODE_KINDS[name]
  const status = str(state.status)
  const action: Action = {
    kind: known?.kind ?? 'other',
    title: known?.title ?? name,
    target: known === undefined ? shortJson(input) : firstString(input, known.fields),
    detail: output,
    status: status === 'completed' ? 'ok' : status === 'error' ? 'failed' : 'pending',
  }
  if (action.kind === 'write') {
    action.detail = replacementDiff('', str(input.content) ?? '')
  } else if (action.kind === 'edit') {
    action.detail = replacementDiff(
      str(input.oldString) ?? str(input.old_string) ?? '',
      str(input.newString) ?? str(input.new_string) ?? '',
    )
  } else if (action.kind === 'read') {
    action.detail = null
  }
  return action
}

// A file a tool call made or changed, when it did.
function noteChange(action: Action, changes: FileChange[]): void {
  if (action.status !== 'ok' || action.target === null) return
  if (action.kind === 'write') changes.push({ path: action.target, change: 'add' })
  else if (action.kind === 'edit') changes.push({ path: action.target, change: 'update' })
}

function readOpencode(events: readonly Json[]): Activity {
  const actions: Action[] = []
  const changes: FileChange[] = []
  const stats = emptyStats()
  let first: number | null = null
  let last: number | null = null

  for (const event of events) {
    const type = str(event.type)
    const part = obj(event.part)
    const at = num(event.timestamp)
    const continued = continuedWith(event)
    if (continued !== null) {
      actions.push(continued)
      continue
    }
    if (at !== null) {
      first ??= at
      last = at
    }
    if (type === 'text' && part !== null) {
      const text = str(part.text) ?? ''
      if (text.trim() !== '' && !isResultEnvelope(text)) {
        actions.push({
          kind: 'message',
          title: 'Said',
          target: null,
          detail: saidText(text),
          status: 'ok',
        })
      }
    } else if (type === 'tool_use' && part !== null) {
      const state = obj(part.state) ?? {}
      const action = opencodeAction(str(part.tool) ?? 'tool', state, str(state.output))
      actions.push(action)
      noteChange(action, changes)
    } else if (type === 'step_finish' && part !== null) {
      const tokens = obj(part.tokens)
      stats.inputTokens = (stats.inputTokens ?? 0) + (num(tokens?.input) ?? 0)
      stats.outputTokens = (stats.outputTokens ?? 0) + (num(tokens?.output) ?? 0)
      const cost = num(part.cost)
      if (cost !== null) stats.costUsd = (stats.costUsd ?? 0) + cost
    } else if (type === 'error') {
      const error = obj(event.error)
      actions.push({
        kind: 'error',
        title: 'Failed',
        target: null,
        detail: str(error?.message) ?? str(error?.type),
        status: 'failed',
      })
    }
  }
  if (first !== null && last !== null) stats.durationMs = last - first
  return { harness: 'Opencode', actions, changes: dedupe(changes), stats }
}

// ---- Shared

function shortJson(value: unknown): string {
  return shortText(JSON.stringify(value) ?? '')
}

function shortText(text: string): string {
  return text.length > 200 ? `${text.slice(0, 200)}…` : text
}

// A file that is changed twice is listed once, as what the first change made of it.
function dedupe(changes: readonly FileChange[]): FileChange[] {
  const seen = new Map<string, FileChange>()
  for (const change of changes) if (!seen.has(change.path)) seen.set(change.path, change)
  return [...seen.values()]
}

// The activity in a transcript, whichever harness wrote it. A transcript that
// is not in a form this knows has no actions.
export function readActivity(text: string): Activity {
  const events = lines(text)
  switch (harnessOf(events)) {
    case 'Claude':
      return readClaude(events)
    case 'Codex':
      return readCodex(events)
    case 'Opencode':
      return readOpencode(events)
    case 'unknown':
      return { harness: 'unknown', actions: [], changes: [], stats: emptyStats() }
  }
}

// One session of a step visit, as the run's record names it.
export interface RecordedSession {
  attempt: number
  succeeded: boolean
  // Null for a session that wrote none, such as a scripted run's.
  transcript: string | null
}

// The sessions of each visit to a step, in the order of the visits: a try is
// recorded when it ends, under the visit that is going on.
export function sessionsByVisit(events: readonly RunEvent[]): RecordedSession[][] {
  const visits: RecordedSession[][] = []
  for (const event of withoutContinuedStarts(events)) {
    if (event.kind === 'step.started') {
      visits.push([])
    } else if (event.kind === 'session.finished') {
      const detail = obj(event.detail)
      const transcript = str(detail?.transcript)
      const current = visits.at(-1)
      if (current !== undefined) {
        current.push({
          attempt: num(detail?.attempt) ?? current.length + 1,
          succeeded: detail?.succeeded === true,
          transcript,
        })
      }
    }
  }
  return visits
}

// ---- A session that is followed as it goes

// The command of a shell tool call, which a harness writes as text, as a list
// of words, or as `bash -lc <script>`.
function commandOf(args: Json): string | null {
  const raw = args.command ?? args.cmd
  if (typeof raw === 'string') return unwrapShell(raw)
  const words = list(raw).filter((w): w is string => typeof w === 'string')
  if (words.length === 0) return null
  const wrapped =
    words.length === 3 &&
    /(?:^|\/)(?:ba|z)?sh$/.test(words[0] ?? '') &&
    /^-l?c$/.test(words[1] ?? '')
  return wrapped ? (words[2] ?? null) : words.join(' ')
}

function parseJson(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return null
  }
}

// The text of an output that is the output itself, JSON with it in `output`, or a list of
// blocks of text, the first of which says how a script ended.
function outputText(raw: unknown): { text: string; failed: boolean } {
  if (typeof raw !== 'string') {
    const text = toolOutput(raw) ?? ''
    return { text, failed: text.startsWith('Script failed') }
  }
  const parsed = obj(parseJson(raw))
  if (parsed !== null && typeof parsed.output === 'string') {
    const code = num(obj(parsed.metadata)?.exit_code)
    return { text: parsed.output, failed: code !== null && code !== 0 }
  }
  return { text: raw, failed: false }
}

// The files a patch in the form Codex gives names, and what it does to each.
function patchFiles(patch: string): FileChange[] {
  const changes: FileChange[] = []
  for (const match of patch.matchAll(/^\*\*\* (Add|Update|Delete) File: (.+)$/gm)) {
    const how = match[1]
    changes.push({
      path: (match[2] ?? '').trim(),
      change: how === 'Add' ? 'add' : how === 'Delete' ? 'delete' : 'update',
    })
  }
  return changes
}

// What the harness adds to a message is not what the person typed: a block of it that
// opens a tag, as those around an attached image do, or the instructions of the project.
function isContext(text: string): boolean {
  const first = text.trimStart()
  return first.startsWith('<') || first.startsWith('# AGENTS.md')
}

// The rollout file of a Codex session: one record for each message, thought, tool
// call and what came of it.
function readCodexRollout(events: readonly Json[]): Activity {
  const actions: Action[] = []
  const changes: FileChange[] = []
  const calls = new Map<string, Action>()

  for (const event of events) {
    if (event.type !== 'response_item') continue
    const item = obj(event.payload)
    if (item === null) continue
    switch (item.type) {
      case 'message': {
        const text = list(item.content)
          .map((part) => str(obj(part)?.text))
          .filter((t) => t !== null)
          .filter((t) => item.role !== 'user' || !isContext(t))
          .join('\n')
        if (text.trim() === '') break
        if (item.role === 'user') {
          actions.push({ kind: 'prompt', title: 'You', target: null, detail: text, status: 'ok' })
        } else if (item.role === 'assistant') {
          actions.push({
            kind: 'message',
            title: 'Said',
            target: null,
            detail: saidText(text),
            status: 'ok',
          })
        }
        break
      }
      case 'reasoning': {
        const text = list(item.summary)
          .map((part) => str(obj(part)?.text))
          .filter((t) => t !== null)
          .join('\n')
        if (text.trim() !== '') {
          actions.push({
            kind: 'thinking',
            title: 'Thought',
            target: null,
            detail: text,
            status: 'ok',
          })
        }
        break
      }
      case 'function_call': {
        const name = str(item.name) ?? 'tool'
        const args = obj(parseJson(str(item.arguments) ?? '')) ?? {}
        const command = commandOf(args)
        const action: Action = {
          kind: command === null ? 'other' : 'command',
          title: command === null ? name : 'Ran',
          target: command ?? shortJson(args),
          detail: null,
          status: 'pending',
        }
        actions.push(action)
        const id = str(item.call_id)
        if (id !== null) calls.set(id, action)
        break
      }
      case 'custom_tool_call': {
        const name = str(item.name) ?? 'tool'
        const input = str(item.input) ?? ''
        const files = name === 'apply_patch' ? patchFiles(input) : []
        const first = files[0]
        const action: Action =
          name === 'apply_patch'
            ? {
                kind: first?.change === 'add' ? 'write' : 'edit',
                title:
                  first?.change === 'add'
                    ? 'Wrote'
                    : first?.change === 'delete'
                      ? 'Deleted'
                      : 'Edited',
                target: first?.path ?? null,
                detail: input,
                status: 'pending',
              }
            : {
                kind: 'other',
                title: name,
                target: shortText(input.trim().replace(/\s+/g, ' ')),
                detail: input,
                status: 'pending',
              }
        actions.push(action)
        changes.push(...files)
        const id = str(item.call_id)
        if (id !== null) calls.set(id, action)
        break
      }
      case 'function_call_output':
      case 'custom_tool_call_output': {
        const action = calls.get(str(item.call_id) ?? '')
        if (action === undefined) break
        const { text, failed } = outputText(item.output)
        action.status = failed ? 'failed' : 'ok'
        // What a patch did is its diff, unless it failed. The input of a tool that is given
        // text stays above what came of it.
        if (action.kind === 'edit' || action.kind === 'write') {
          if (failed) action.detail = text
        } else if (item.type === 'custom_tool_call_output') {
          action.detail = [action.detail, text].filter(Boolean).join('\n\n')
        } else {
          action.detail = text
        }
        break
      }
      case 'web_search_call': {
        const query = str(obj(item.action)?.query)
        actions.push({
          kind: 'search',
          title: 'Searched the web',
          target: query,
          detail: null,
          status: 'ok',
        })
        break
      }
    }
  }
  return { harness: 'Codex', actions, changes: dedupe(changes), stats: emptyStats() }
}

// What the person typed, without what the Synapse plugin adds after it to the first message
// of a session.
function typedText(text: string): string {
  const marker = text.indexOf('[SYNAPSE-SESSION-START]')
  return (marker === -1 ? text : text.slice(0, marker)).trim()
}

// The messages of an OpenCode session as `opencode session export` lists them, each on a line:
// the person's, the model's with its thoughts, tool calls and answers, and the markers of
// when it was idle. A message that came again is the message as it is now.
function readOpencodeSession(events: readonly Json[]): Activity {
  const actions: Action[] = []
  const changes: FileChange[] = []
  const stats = emptyStats()
  for (const message of latestById(events)) {
    const type = str(message.type)
    if (type === 'user') {
      const said = typedText(str(message.text) ?? '')
      if (said !== '') {
        actions.push({ kind: 'prompt', title: 'You', target: null, detail: said, status: 'ok' })
      }
    } else if (type === 'assistant') {
      for (const part of list(message.content).map(obj)) {
        if (part === null) continue
        if (part.type === 'reasoning') {
          const thought = str(part.text) ?? ''
          if (thought.trim() !== '') {
            actions.push({
              kind: 'thinking',
              title: 'Thought',
              target: null,
              detail: thought,
              status: 'ok',
            })
          }
        } else if (part.type === 'text') {
          const text = str(part.text) ?? ''
          if (text.trim() !== '' && !isResultEnvelope(text)) {
            actions.push({
              kind: 'message',
              title: 'Said',
              target: null,
              detail: saidText(text),
              status: 'ok',
            })
          }
        } else if (part.type === 'tool') {
          const state = obj(part.state) ?? {}
          const output = list(state.content)
            .map((piece) => str(obj(piece)?.text))
            .filter((text) => text !== null)
            .join('\n')
          const action = opencodeAction(
            str(part.name) ?? 'tool',
            state,
            output === '' ? null : output,
          )
          actions.push(action)
          noteChange(action, changes)
        }
      }
      const tokens = obj(message.tokens)
      stats.inputTokens = (stats.inputTokens ?? 0) + (num(tokens?.input) ?? 0)
      stats.outputTokens = (stats.outputTokens ?? 0) + (num(tokens?.output) ?? 0)
      stats.costUsd = (stats.costUsd ?? 0) + (num(message.cost) ?? 0)
    }
  }
  return { harness: 'Opencode', actions, changes: dedupe(changes), stats }
}

// The messages of lines that may repeat a message that has changed since, in the order
// they first came, each as it came last.
function latestById(events: readonly Json[]): Json[] {
  const byId = new Map<string, Json>()
  const anonymous: Json[] = []
  for (const event of events) {
    const id = str(event.id)
    if (id === null) anonymous.push(event)
    else byId.set(id, event)
  }
  return [...byId.values(), ...anonymous]
}

// A harness whose sessions the app can follow.
export type FollowedHarness = 'Claude' | 'Codex' | 'Opencode'

// The conversation of a harness's session, which is followed as it goes: the lines of the
// session file of Claude Code or Codex, or the messages of an OpenCode session.
export function readSessionLog(harness: FollowedHarness, text: string): Activity {
  const events = lines(text)
  if (harness === 'Opencode') return readOpencodeSession(events)
  return harness === 'Claude' ? readClaude(events, true) : readCodexRollout(events)
}

// The activity in the transcript an interactive step recorded: the harness's own session file,
// or OpenCode's export, read with the reader of the harness its lines show. A transcript read
// while it is written can start and end mid-line; those lines are skipped. Any other
// transcript is read as what a headless step printed.
export function readRecordedSession(text: string): Activity {
  const events = lines(text)
  const rollout = ['session_meta', 'response_item', 'turn_context', 'event_msg', 'compacted']
  if (events.some((event) => rollout.includes(str(event.type) ?? ''))) {
    return readCodexRollout(events)
  }
  const exported = events.some((event) => {
    const type = str(event.type)
    return (
      type === 'idle' ||
      (type === 'user' && typeof event.text === 'string') ||
      (type === 'assistant' && Array.isArray(event.content))
    )
  })
  if (exported) return readOpencodeSession(events)
  // A headless Claude step prints an init line first; a session file has none.
  const printed = events.some((e) => str(e.type) === 'system' && str(e.subtype) === 'init')
  if (!printed && events.some((event) => obj(event.message) !== null)) {
    return readClaude(events, true)
  }
  return readActivity(text)
}

// What a conversation's lines are after more have come. A session file only grows, so its
// lines are added. OpenCode sends a message again each time it changes, whole, and the
// new one takes the place of the one it replaces, so that a message that is written word by
// word is held once.
export function mergeSessionLines(
  harness: FollowedHarness,
  have: readonly string[],
  more: readonly string[],
): string[] {
  if (harness !== 'Opencode') return [...have, ...more]
  const merged = [...have]
  const places = new Map<string, number>()
  merged.forEach((line, index) => {
    const id = messageId(line)
    if (id !== null) places.set(id, index)
  })
  for (const line of more) {
    const id = messageId(line)
    const at = id === null ? undefined : places.get(id)
    if (at !== undefined) {
      merged[at] = line
    } else {
      if (id !== null) places.set(id, merged.length)
      merged.push(line)
    }
  }
  return merged
}

function messageId(line: string): string | null {
  try {
    return str(obj(JSON.parse(line))?.id)
  } catch {
    return null
  }
}
