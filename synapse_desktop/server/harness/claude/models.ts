// The models Claude Code can be asked to use: it names its aliases when it is asked, in a session
// that does not call a model, what its `/model` command takes.

import { MODEL_NAME } from '../../../shared/models.ts'
import type { ModelCatalog } from '../../../shared/transport.ts'
import { COLOUR, type RunProgram } from '../parts.ts'

// The aliases Claude Code takes, from the answer of its `/model` command: `Current model: X` and
// `Usage: /model <name>. Available: a, b, c, or a full model ID.`
export function parseClaudeModels(stdout: string): { current: string | null; names: string[] } {
  const text = stdout.replace(COLOUR, '')
  const current = /Current model:\s*`?([^`\n]+?)`?\s*$/m.exec(text)?.[1] ?? null
  const list = /Available:\s*(.+?)(?:,?\s*or a full model ID)?\.?\s*$/m.exec(text)?.[1]
  const names = (list ?? '')
    .split(',')
    .map((name) => name.trim())
    .filter((name) => MODEL_NAME.test(name))
  return { current, names: [...new Set(names)] }
}

// The models Claude Code names, with a note of the current one.
export function claudeCatalog(stdout: string): ModelCatalog {
  const { current, names } = parseClaudeModels(stdout)
  return {
    models: names.map((id) => ({ id, provider: null, available: true, detail: null })),
    readAt: null,
    note:
      names.length === 0
        ? null
        : `${current === null ? '' : `It is on ${current} now. `}Any full model ID can be typed as well.`,
  }
}

export async function claudeModels(run: RunProgram, env: NodeJS.ProcessEnv): Promise<ModelCatalog> {
  // A command of the session that is answered here, without a call to a model, and kept out of
  // the sessions the person has.
  const answer = await run('claude', ['-p', '/model', '--no-session-persistence'], env)
  return answer.code === 0 ? claudeCatalog(answer.stdout) : { models: [], note: null, readAt: null }
}
