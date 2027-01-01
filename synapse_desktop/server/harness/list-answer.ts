// What `synapse harness` answers with `--json`, for the tests that stand in for `synapse`.

import type { CliResult } from '../../shared/transport.ts'
import type { HarnessSession, HarnessState } from './registry.ts'

// Each harness not named has no Synapse.
export function listAnswer(...states: HarnessState[]): CliResult {
  const harnesses = (['Claude', 'Codex', 'Opencode'] as const).map((name) => {
    const state = states.find((s) => s.harness === name)
    return {
      name,
      label: name,
      program: name.toLowerCase(),
      path: null,
      installed: state?.installed ?? false,
      hook: state?.hook ?? null,
    }
  })
  return {
    code: 0,
    stdout: JSON.stringify({ format: 'synapse-harnesses/v1', harnesses }) + '\n',
    stderr: '',
  }
}

export function sessionAnswer(session: HarnessSession): CliResult {
  return {
    code: 0,
    stdout: JSON.stringify({ format: 'synapse-harness-session/v1', ...session }) + '\n',
    stderr: '',
  }
}
