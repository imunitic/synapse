// The models OpenCode can be asked to use: it prints its catalogue, and the providers it is
// connected to.

import type { ModelCatalog, ModelOption } from '../../../shared/transport.ts'
import { COLOUR, type RunProgram } from '../parts.ts'

// The models in the output of `opencode models`: a line for each, `provider/model`.
export function parseOpencodeModels(stdout: string): { id: string; provider: string }[] {
  const found: { id: string; provider: string }[] = []
  const seen = new Set<string>()
  for (const raw of stdout.replace(COLOUR, '').split('\n')) {
    const id = raw.trim()
    const slash = id.indexOf('/')
    if (slash < 1 || slash === id.length - 1 || /\s/.test(id) || seen.has(id)) continue
    seen.add(id)
    found.push({ id, provider: id.slice(0, slash) })
  }
  return found
}

// The name a provider is listed by in `opencode models` from the name `opencode auth list` shows:
// `OpenRouter` is `openrouter`.
function slug(name: string): string {
  return name.toLowerCase().replace(/[^a-z0-9]/g, '')
}

// The providers OpenCode has credentials for, from `opencode auth list`: a line for each, its
// name first and then how it is connected, with lines around them that are not providers.
export function connectedProviders(authList: string): Set<string> {
  const names = new Set<string>()
  for (const raw of authList.replace(COLOUR, '').split('\n')) {
    const line = raw.trim()
    const row = /^([A-Za-z][A-Za-z0-9 ._-]*?)\s{2,}\S/.exec(line)
    if (row?.[1] !== undefined) names.add(slug(row[1]))
  }
  return names
}

// The provider that serves a model on OpenCode itself, which needs no credentials of the person's.
const OWN_PROVIDER = 'opencode'

// The models OpenCode lists, those of a connected provider first.
export function opencodeCatalog(modelsOutput: string, authOutput: string): ModelCatalog {
  const connected = connectedProviders(authOutput)
  const models: ModelOption[] = parseOpencodeModels(modelsOutput).map(({ id, provider }) => ({
    id,
    provider,
    available: provider === OWN_PROVIDER || connected.has(slug(provider)),
    detail: null,
  }))
  // What can be used comes first, and then by name, by the code points of the names so that the order
  // is the same wherever it is read.
  models.sort(
    (a, b) => Number(b.available) - Number(a.available) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0),
  )
  const usable = models.filter((m) => m.available).length
  return {
    models,
    readAt: null,
    note:
      models.length === 0
        ? 'OpenCode listed no models.'
        : usable === models.length
          ? null
          : `${usable} of the ${models.length} models are of providers that are connected; the others need a login first.`,
  }
}

export async function opencodeModels(
  run: RunProgram,
  env: NodeJS.ProcessEnv,
): Promise<ModelCatalog> {
  const [models, auth] = await Promise.all([
    run('opencode', ['models'], env),
    run('opencode', ['auth', 'list'], env),
  ])
  return models.code === 0
    ? opencodeCatalog(models.stdout, auth.code === 0 ? auth.stdout : '')
    : { models: [], note: null, readAt: null }
}
