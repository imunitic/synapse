// OpenCode with no terminal: the session that answers, the one that writes or reads the vault,
// and the text among the events they print.

import { HELPERS, TAG_FILES } from '../note-access.ts'
import { member, type HarnessLaunch } from '../parts.ts'

// OpenCode's `-m M#E`. It takes the variant only as part of a model, so an effort without one
// adds nothing; the caller refuses that case before it gets here.
export function modelArgs(model?: string, effort?: string): string[] {
  if (model === undefined) return []
  return ['-m', effort === undefined ? model : `${model}#${effort}`]
}

// What a session that writes may use: a command is allowed by its start, and all else is denied.
export const OPENCODE_PERMISSION: {
  bash: Record<string, string>
  edit: Record<string, string>
  webfetch: string
} = {
  bash: {
    '*': 'deny',
    'synapse *': 'allow',
    ...Object.fromEntries(HELPERS.map((command) => [`${command} *`, 'allow'])),
  },
  edit: { '*': 'deny', ...Object.fromEntries(TAG_FILES.map((file) => [file, 'allow'])) },
  webfetch: 'deny',
}

// The same for a session that only reads: the commands that read and search the vault, and every
// other command and every edit denied.
export const OPENCODE_READ_PERMISSION: {
  bash: Record<string, string>
  edit: Record<string, string>
  webfetch: string
} = {
  bash: {
    '*': 'deny',
    'synapse vault-search-text *': 'allow',
    'synapse vault-list*': 'allow',
    'synapse vault-read *': 'allow',
  },
  edit: { '*': 'deny' },
  webfetch: 'deny',
}

const permissions = (permission: object) => ({
  OPENCODE_CONFIG_CONTENT: JSON.stringify({ permission }),
})

export const opencodeLaunch: HarnessLaunch = {
  allowsOnlyListedCommands: true,
  writesFromFiles: false,
  effortNeedsModel: 'an OpenCode variant needs a model',

  // OpenCode has no flag for added instructions, so they go in front of the prompt.
  answerCommand: ({ model, effort, system, prompt, onLine }) => ({
    program: 'opencode',
    args: [
      'run',
      '--standalone',
      ...(onLine === undefined ? [] : ['--format', 'json']),
      '--auto',
      '--archived',
      ...modelArgs(model, effort),
      `${system}\n\n${prompt}`,
    ],
    env: permissions({
      edit: 'deny',
      bash: 'deny',
      webfetch: 'deny',
      external_directory: 'deny',
    }),
    stdin: '',
  }),

  noteCommand: ({ plan, prompt, model, effort, stream, access }) => ({
    args: [
      'run',
      '--standalone',
      ...(stream ? ['--format', 'json'] : []),
      '--auto',
      '--archived',
      ...plan.args,
      ...modelArgs(model, effort),
      prompt,
    ],
    env: permissions(access === 'read' ? OPENCODE_READ_PERMISSION : OPENCODE_PERMISSION),
    stdin: '',
  }),

  // The `text` parts of the last message, joined.
  finalText: (events) => {
    let message: unknown = null
    let answer = ''
    for (const event of events) {
      if (event.type !== 'text') continue
      const from = member(event.part, 'messageID')
      if (from !== message) {
        message = from
        answer = ''
      }
      const text = member(event.part, 'text')
      if (typeof text === 'string') answer += text
    }
    return answer
  },
}
