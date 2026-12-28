// The settings of `synapse.conf`, as `synapse config list --format json` gives
// them, and the calls that change one.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'

const settingSchema = z.object({
  key: z.string(),
  kind: z.enum(['path', 'list', 'number', 'toggle', 'switch', 'choice']),
  description: z.string(),
  default: z.string().nullable(),
  required: z.boolean(),
  // A variable of the same name can set it.
  environment: z.boolean(),
  // The words a choice takes; a Synapse from before there were choices does not say.
  choices: z.array(z.string()).default([]),
  // What is in force.
  value: z.string().nullable(),
  source: z.enum(['environment', 'file', 'default', 'unset']),
  // The file that defines it and what it says there, as written.
  file: z.string().nullable(),
  file_value: z.string().nullable(),
  shadowed: z.boolean(),
})

const listSchema = z.object({
  format: z.literal('synapse-config/v1'),
  conf: z.object({ read: z.string().nullable(), write: z.string().nullable() }),
  settings: z.array(settingSchema),
})

// One setting of Synapse's configuration.
export type SynapseSetting = z.infer<typeof settingSchema>

// The settings and the files they are read from and written to.
export interface SynapseSettings {
  // The file read, and the one a new setting is written to.
  read: string | null
  write: string | null
  settings: SynapseSetting[]
}

async function config(transport: Transport, args: string[]): Promise<string> {
  const result = await transport.cli('synapse', ['config', ...args])
  if (result.code !== 0) {
    throw new Error(result.stderr.trim() === '' ? `config ${args[0]} failed` : result.stderr.trim())
  }
  return result.stdout
}

// Throws when `synapse` cannot be run or answers in a form this app does not
// know.
export async function loadSettings(transport: Transport): Promise<SynapseSettings> {
  const text = await config(transport, ['list', '--format', 'json'])
  let json: unknown
  try {
    json = JSON.parse(text)
  } catch {
    throw new Error('config list did not answer JSON')
  }
  const parsed = listSchema.safeParse(json)
  if (!parsed.success) throw new Error('config list answered a form this app does not know')
  return {
    read: parsed.data.conf.read,
    write: parsed.data.conf.write,
    settings: parsed.data.settings,
  }
}

// Writes the setting into the file that holds it. Throws with the program's own
// reason when the value does not fit.
export async function saveSetting(transport: Transport, key: string, value: string): Promise<void> {
  await config(transport, ['set', key, value])
}

// Removes the setting from its file, so that it is what it is when nothing sets it.
export async function clearSetting(transport: Transport, key: string): Promise<void> {
  await config(transport, ['unset', key])
}

// The names in a list setting, in order.
export function listItems(value: string | null): string[] {
  return (value ?? '')
    .split(',')
    .map((item) => item.trim())
    .filter((item) => item !== '')
}

// The words of the choice that leaves a setting out of the file: they say what applies then.
export function defaultChoice(setting: Pick<SynapseSetting, 'default'>): string {
  return setting.default === null ? 'default' : `default (${setting.default})`
}

// The words a setting is chosen from, or null for a setting that is typed or ticked.
export function wordsOf(setting: Pick<SynapseSetting, 'kind' | 'choices'>): string[] | null {
  if (setting.kind === 'switch') return ['on', 'off']
  if (setting.kind === 'choice') return setting.choices
  return null
}

// The value of a list setting made of these names.
export function joinItems(items: readonly string[]): string {
  return items.join(',')
}

// What the program would answer to a value for a number setting, so that a
// form can say so before asking.
export function isWholeNumber(text: string): boolean {
  return /^[0-9]{1,9}$/.test(text)
}

// The pages the settings of synapse.conf are shown on. The vault's own setting is
// on the vault page, as its own card; a setting that is not named here is with the
// code graph, which is what most of them are about.
export type SettingsGroup = 'vault' | 'graph' | 'brain'

const GROUPS: Record<string, SettingsGroup> = {
  SYNAPSE_VAULT_INTEGRATIONS: 'vault',
  SYNAPSE_VAULT_PUSH_EVERY: 'vault',
  SYNAPSE_BRAIN: 'brain',
  SYNAPSE_BRAIN_LOOKUP: 'brain',
  SYNAPSE_BRAIN_STOP: 'brain',
  SYNAPSE_BRAIN_IRREVERSIBLE: 'brain',
  SYNAPSE_BRAIN_SLEEP: 'brain',
  SYNAPSE_BRAIN_EVICT: 'brain',
  SYNAPSE_BRAIN_SIZE: 'brain',
  SYNAPSE_BRAIN_SHOWN: 'brain',
  SYNAPSE_BRAIN_SLEEP_TOKENS: 'brain',
  SYNAPSE_BRAIN_STAND_TURNS: 'brain',
  SYNAPSE_BRAIN_EXPERIENCE: 'brain',
  SYNAPSE_BRAIN_EXPERIENCE_SESSION: 'brain',
  SYNAPSE_BRAIN_EXPERIENCE_SIZE: 'brain',
  SYNAPSE_BRAIN_EXPERIENCE_DAYS: 'brain',
  SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS: 'brain',
  SYNAPSE_BRAIN_INTENTION_SIZE: 'brain',
  SYNAPSE_PERSONALITY: 'brain',
  SYNAPSE_PERSONALITY_EVICT: 'brain',
}

// The group of the settings page a key belongs to.
export function groupOf(key: string): SettingsGroup {
  return GROUPS[key] ?? 'graph'
}

// The settings of one group, which the vault's own setting is not part of.
export function settingsOf(
  settings: readonly SynapseSetting[],
  group: SettingsGroup,
): SynapseSetting[] {
  return settings.filter((s) => s.key !== 'SYNAPSE_VAULT_DIR' && groupOf(s.key) === group)
}
