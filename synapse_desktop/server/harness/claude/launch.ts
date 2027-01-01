// Claude Code with no terminal: the session that answers, the one that writes or reads the
// vault, and the text among the events they print.

import { HELPERS, LIST_FILES, TAG_FILES } from '../note-access.ts'
import type { HarnessLaunch } from '../parts.ts'

// Claude's `--model M --effort E`; nothing for what is absent.
export function modelArgs(model?: string, effort?: string): string[] {
  return [
    ...(model === undefined ? [] : ['--model', model]),
    ...(effort === undefined ? [] : ['--effort', effort]),
  ]
}

// What a session may use: the skills, the Synapse program with the
// read-only commands, reading the files the skills keep their lists in, adding to
// the tag vocabulary, and editing the files of its own folder, which is empty and
// removed when the session ends. A command that chains one of these with anything
// else is refused whole, and anything else is refused, not asked.
export const NOTE_TOOLS = [
  'Skill',
  'Read',
  ...LIST_FILES.map((file) => `Read(${file})`),
  'Bash(synapse *)',
  ...HELPERS.map((command) => `Bash(${command} *)`),
  ...TAG_FILES.map((file) => `Edit(${file})`),
  'Edit(./**)',
].join(',')

// What a session that only reads may use: the three vault commands that read and
// search, and nothing else, no skill, no file and no edit.
export const READ_TOOLS = [
  'Bash(synapse vault-search-text *)',
  'Bash(synapse vault-list)',
  'Bash(synapse vault-list *)',
  'Bash(synapse vault-read *)',
].join(',')

export const claudeLaunch: HarnessLaunch = {
  allowsOnlyListedCommands: true,
  writesFromFiles: true,

  answerCommand: ({ model, effort, system, prompt, onLine }) => ({
    program: 'claude',
    args: [
      '-p',
      '--output-format',
      onLine === undefined ? 'text' : 'stream-json',
      ...(onLine === undefined ? [] : ['--verbose']),
      '--no-session-persistence',
      '--permission-mode',
      'dontAsk',
      '--tools',
      '',
      '--append-system-prompt',
      system,
      ...modelArgs(model, effort),
    ],
    env: {},
    stdin: prompt,
  }),

  noteCommand: ({ plan, prompt, model, effort, stream, access }) => ({
    args: [
      '-p',
      '--output-format',
      ...(stream ? ['stream-json', '--verbose'] : ['text']),
      '--no-session-persistence',
      '--permission-mode',
      'dontAsk',
      '--allowedTools',
      // The folder of the Synapse package, when it is loaded for the session, is
      // there to be read: its skills and the schemas the vault holds notes to.
      access === 'read'
        ? READ_TOOLS
        : plan.env.SYNAPSE_CONTENT_ROOT === undefined
          ? NOTE_TOOLS
          : `${NOTE_TOOLS},Read(${plan.env.SYNAPSE_CONTENT_ROOT}/**)`,
      ...plan.args,
      ...modelArgs(model, effort),
    ],
    env: {},
    stdin: prompt,
  }),

  // The text of the last `result` event.
  finalText: (events) => {
    const result = events.findLast((event) => event.type === 'result')
    return typeof result?.result === 'string' ? result.result : ''
  },
}
