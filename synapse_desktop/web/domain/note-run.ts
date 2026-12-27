// What the page shows of a run that is going on: how long it has run, and what the agent is doing
// now, read from the stream-json lines a Claude run publishes.

import { readActivity, type Activity } from './activity.ts'

const pad = (n: number) => String(n).padStart(2, '0')

// How long a run has gone on: `0:42` and `12:05` under an hour, `1:02:03` from an hour.
export function formatElapsed(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000))
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor((total % 3600) / 60)
  const seconds = total % 60
  return hours > 0 ? `${hours}:${pad(minutes)}:${pad(seconds)}` : `${minutes}:${pad(seconds)}`
}

// Claude's events that are not messages: what `readActivity` reads is the others.
const CLAUDE_NOT_MESSAGES = new Set(['system', 'result', 'rate_limit_event'])

// The lines that are events of a session, of any harness, as one text that `readActivity` reads.
// Claude's `system`, `result` and `rate_limit_event` lines and anything that is not a JSON object
// are left out.
export function eventLines(lines: readonly string[]): string {
  return lines
    .filter((line) => {
      try {
        const event: unknown = JSON.parse(line)
        if (typeof event !== 'object' || event === null || Array.isArray(event)) return false
        const type = (event as { type?: unknown }).type
        return typeof type !== 'string' || !CLAUDE_NOT_MESSAGES.has(type)
      } catch {
        return false
      }
    })
    .join('\n')
}

// What the agent of a note run has done, from the lines it has printed.
export function activityOfRun(lines: readonly string[]): Activity {
  return readActivity(eventLines(lines))
}

// The latest action in a run's stream lines as a sentence, or null when there is none.
export function actionOf(lines: readonly string[]): string | null {
  return latestAction(activityOfRun(lines))
}

const COMMAND_LIMIT = 60

function fileName(path: string): string {
  return (
    path
      .split('/')
      .filter((part) => part !== '')
      .pop() ?? path
  )
}

// The newest action as a sentence, or null when there are none.
export function latestAction(activity: Activity): string | null {
  const action = activity.actions.at(-1)
  if (action === undefined) return null
  const target = action.target
  switch (action.kind) {
    case 'read':
      return target === null ? 'Reading' : `Reading ${fileName(target)}`
    case 'write':
      return target === null ? 'Writing' : `Writing ${fileName(target)}`
    case 'edit':
      return target === null ? 'Editing' : `Editing ${fileName(target)}`
    case 'command': {
      if (target === null) return 'Running a command'
      const shown = target.length > COMMAND_LIMIT ? `${target.slice(0, COMMAND_LIMIT)}…` : target
      return `Running ${shown}`
    }
    case 'search':
      return target === null ? 'Searching' : `Searching ${target}`
    case 'message':
      return 'Writing a reply'
    case 'thinking':
      return 'Thinking'
    default:
      return 'Working'
  }
}
