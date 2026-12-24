// The app's own settings, kept in one JSON file.

import { mkdir, readFile, rename, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import {
  MAX_HOME_CARDS,
  defaultConfig,
  removedHomeCardIds,
  removedVaultCardId,
  storedConfigSchema,
  vaultViewCards,
} from '../shared/calls.ts'
import type { AppConfig } from '../shared/transport.ts'
import { expandConfigPaths } from './home.ts'
import type { Environment } from './roots.ts'

// $XDG_CONFIG_HOME/synapse-desktop/config.json, or ~/.config/synapse-desktop/config.json.
export function configFile({ env, home }: Environment): string {
  const base = env.XDG_CONFIG_HOME ? env.XDG_CONFIG_HOME : join(home, '.config')
  return join(base, 'synapse-desktop', 'config.json')
}

// What the file says. A missing file is the default configuration; a file that
// does not parse is an error.
export async function loadStoredConfig(file: string): Promise<AppConfig> {
  let text: string
  try {
    text = await readFile(file, 'utf8')
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { ...defaultConfig }
    throw error
  }
  return withoutRemovedCards(withVaultViewCards(storedConfigSchema.parse(JSON.parse(text))))
}

// A stored config whose layout still names the Vault card, with the cards over the shipped views in
// its place: their ids where `vault` stood, and the cards added to `homeCards` (as many as fit).
// Once saved, the layout no longer names `vault`, so this happens once. A card of a person's own
// with the id `vault` keeps its place.
export function withVaultViewCards(config: AppConfig): AppConfig {
  const { homeLayout, homeCards } = config
  const placed = [...homeLayout.wide, ...homeLayout.left, ...homeLayout.right]
  if (!placed.includes(removedVaultCardId)) return config
  if (homeCards.some((card) => card.id === removedVaultCardId)) return config
  const ids = vaultViewCards.map((card) => card.id).filter((id) => !placed.includes(id))
  const replace = (list: string[]) => list.flatMap((id) => (id === removedVaultCardId ? ids : [id]))
  const cards = [...homeCards]
  for (const card of vaultViewCards) {
    if (cards.length >= MAX_HOME_CARDS) break
    if (!cards.some((other) => other.id === card.id)) cards.push(card)
  }
  return {
    ...config,
    homeCards: cards,
    homeLayout: {
      wide: replace(homeLayout.wide),
      left: replace(homeLayout.left),
      right: replace(homeLayout.right),
    },
  }
}

// A stored config whose layout no longer names the cards the app once drew itself. A card of a
// person's own with such an id keeps its place.
export function withoutRemovedCards(config: AppConfig): AppConfig {
  const { homeLayout, homeCards } = config
  const own = new Set(homeCards.map((card) => card.id))
  const removed = new Set<string>(removedHomeCardIds.filter((id) => !own.has(id)))
  const keep = (list: string[]) => list.filter((id) => !removed.has(id))
  return {
    ...config,
    homeLayout: {
      wide: keep(homeLayout.wide),
      left: keep(homeLayout.left),
      right: keep(homeLayout.right),
    },
  }
}

// Where Synapse keeps its working files when nothing names a place: the same
// `.cache/synapse/work` in the home directory that `synapse` and
// `synapse-pipeline` use, so that the app and the programs look in one place.
export function defaultWorkDir({ home }: Environment): string | null {
  return home === '' ? null : join(home, '.cache', 'synapse', 'work')
}

// The configuration in force. The work directory is SYNAPSE_WORK_DIR when the
// app sets it for its programs or the server was started with it, as for the
// programs themselves, else the one saved, else the default.
export async function loadConfig(file: string, environment: Environment): Promise<AppConfig> {
  const stored = expandConfigPaths(await loadStoredConfig(file), environment.home)
  const named = stored.env.SYNAPSE_WORK_DIR || environment.env.SYNAPSE_WORK_DIR
  return { ...stored, workDir: named || stored.workDir || defaultWorkDir(environment) }
}

// Written beside the file and renamed over it, so a reader never sees half of it.
export async function saveConfig(file: string, config: AppConfig): Promise<void> {
  await mkdir(dirname(file), { recursive: true })
  const temporary = `${file}.tmp`
  await writeFile(temporary, JSON.stringify(config, null, 2) + '\n')
  await rename(temporary, file)
}
