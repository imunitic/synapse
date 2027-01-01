// Codex with no terminal: the session that answers, the one that writes or reads the vault, and
// the text among the events they print.

import { member, type HarnessLaunch } from '../parts.ts'

// Codex's `-m M -c model_reasoning_effort="E"`; nothing for what is absent.
export function modelArgs(model?: string, effort?: string): string[] {
  return [
    ...(model === undefined ? [] : ['-m', model]),
    ...(effort === undefined ? [] : ['-c', `model_reasoning_effort="${effort}"`]),
  ]
}

export const codexLaunch: HarnessLaunch = {
  allowsOnlyListedCommands: false,
  writesFromFiles: false,

  // Codex has no flag for added instructions, so they go in front of the prompt.
  answerCommand: ({ model, effort, system, prompt, onLine }) => ({
    program: 'codex',
    args: [
      'exec',
      ...(onLine === undefined ? [] : ['--json']),
      '--ephemeral',
      '--skip-git-repo-check',
      '-s',
      'read-only',
      ...modelArgs(model, effort),
    ],
    env: {},
    stdin: `${system}\n\n${prompt}`,
  }),

  // The sandbox writes only to the working folder and the folders in `writable`, where the
  // vault and the skills' files are, and has no network. A read session has the read-only one.
  noteCommand: ({ plan, prompt, writable, model, effort, stream, access }) => ({
    args: [
      'exec',
      ...(stream ? ['--json'] : []),
      '--ephemeral',
      '--skip-git-repo-check',
      '-s',
      access === 'read' ? 'read-only' : 'workspace-write',
      '-c',
      'approval_policy="never"',
      ...(access === 'read' ? [] : writable.flatMap((dir) => ['--add-dir', dir])),
      ...plan.args,
      ...modelArgs(model, effort),
      '-',
    ],
    env: {},
    stdin: prompt,
  }),

  // The text of the last completed `agent_message` item.
  finalText: (events) => {
    const done = events.findLast(
      (event) => event.type === 'item.completed' && member(event.item, 'type') === 'agent_message',
    )
    const text = member(done?.item, 'text')
    return typeof text === 'string' ? text : ''
  },
}
