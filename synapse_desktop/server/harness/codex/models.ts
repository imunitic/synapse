// The models Codex can be asked to use: it renders its own catalogue as JSON.

import { z } from 'zod'
import { MODEL_NAME } from '../../../shared/models.ts'
import type { ModelCatalog } from '../../../shared/transport.ts'
import type { RunProgram } from '../parts.ts'

const codexCatalogSchema = z.object({
  models: z.array(
    z.object({
      slug: z.string(),
      display_name: z.string().optional(),
      description: z.string().optional(),
      visibility: z.string().optional(),
      priority: z.number().optional(),
    }),
  ),
})

// The models Codex lists, from its own catalogue as `codex debug models` renders it: the ones it
// shows in its `/model`, in the order it gives them. The ones it keeps out of that list can still
// be typed.
export function codexCatalog(stdout: string): ModelCatalog {
  let json: unknown
  try {
    json = JSON.parse(stdout)
  } catch {
    return { models: [], note: null, readAt: null }
  }
  const parsed = codexCatalogSchema.safeParse(json)
  if (!parsed.success) return { models: [], note: null, readAt: null }
  const shown = parsed.data.models
    .filter((m) => m.visibility === 'list' && MODEL_NAME.test(m.slug))
    .sort((a, b) => (a.priority ?? 1e9) - (b.priority ?? 1e9))
  return {
    models: shown.map((m) => ({
      id: m.slug,
      provider: null,
      available: true,
      detail:
        [m.display_name, m.description].filter((t) => t !== undefined && t !== '').join(': ') ||
        null,
    })),
    note: shown.length === 0 ? null : 'Any model name can be typed as well.',
    readAt: null,
  }
}

export async function codexModels(run: RunProgram, env: NodeJS.ProcessEnv): Promise<ModelCatalog> {
  const answer = await run('codex', ['debug', 'models'], env)
  return answer.code === 0 ? codexCatalog(answer.stdout) : { models: [], note: null, readAt: null }
}
