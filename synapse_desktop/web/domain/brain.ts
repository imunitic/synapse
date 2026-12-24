// What the brain holds, as `synapse brain list` gives it: read, put under its topics in the order of
// the panel, and searched. Pin, unpin and forget are the only things here that change it.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'
import { matchesQuery } from './filter.ts'

export interface BrainCue {
  id: string
  words: string
  // The situation it needs: any, neither, after-error or before-irreversible.
  state: string
  fired: number
  helped: number
}

export interface BrainEntry {
  id: string
  type: 'fragment' | 'experience'
  text: string
  // '' for what has no topic.
  topic: string
  // An experience's: the matter is '' for a stand, and both are '' for a fragment.
  matter: string
  kind: string
  private: boolean
  pinned: boolean
  // Only a pinned one has a severity.
  severity: string | null
  guess: boolean
  foreign: boolean
  source: string
  // Of the source, '' for an experience.
  title: string
  made: string
  // '' for a fragment.
  changed: string
  cues: BrainCue[]
  links: string[]
  uses: number
  lastUsed: string
  lastWoken: { at: string; cue: string } | null
  certainty: { level: string; why: string }
}

export type BrainList = { state: 'off' } | { state: 'ready'; entries: BrainEntry[] }

export interface BrainTopic {
  topic: string
  label: string
  entries: BrainEntry[]
}

export type BrainSource =
  | { kind: 'note'; path: string }
  | { kind: 'session'; harness: string; id: string; day: string }
  | { kind: 'none' }

// What a fragment and an experience both have.
const sharedFields = {
  id: z.string(),
  text: z.string(),
  topic: z.string(),
  private: z.boolean(),
  source: z.string(),
  made: z.string(),
  triggers: z.array(
    z.object({
      id: z.string(),
      terms: z.array(z.string()),
      state: z.string(),
      fired: z.number(),
      helped: z.number(),
    }),
  ),
  uses: z.number(),
  last_used: z.string(),
  last_woken: z.object({ at: z.string(), cue: z.string() }).nullable(),
  certainty: z.object({ level: z.string(), why: z.string() }),
}

const fragmentSchema = z.object({
  ...sharedFields,
  title: z.string(),
  foreign: z.boolean(),
  guess: z.boolean(),
  links: z.array(z.string()),
  severity: z.string().optional(),
})

const experienceSchema = z.object({
  ...sharedFields,
  kind: z.string(),
  matter: z.string(),
  changed: z.string(),
})

const listSchema = z.object({
  format: z.literal('synapse-brain/v1'),
  pinned: z.array(fragmentSchema),
  fragments: z.array(fragmentSchema),
  experiences: z.array(experienceSchema),
})

type Fragment = z.infer<typeof fragmentSchema>
type Experience = z.infer<typeof experienceSchema>

function sharedOf(item: Fragment | Experience) {
  return {
    id: item.id,
    text: item.text,
    topic: item.topic,
    private: item.private,
    source: item.source,
    made: item.made,
    cues: item.triggers.map(({ id, terms, state, fired, helped }) => ({
      id,
      words: terms.join(' '),
      state,
      fired,
      helped,
    })),
    uses: item.uses,
    lastUsed: item.last_used,
    lastWoken: item.last_woken,
    certainty: item.certainty,
  }
}

function fragmentEntry(item: Fragment, pinned: boolean): BrainEntry {
  return {
    ...sharedOf(item),
    type: 'fragment',
    matter: '',
    kind: '',
    pinned,
    severity: item.severity ?? null,
    guess: item.guess,
    foreign: item.foreign,
    title: item.title,
    changed: '',
    links: item.links,
  }
}

function experienceEntry(item: Experience): BrainEntry {
  return {
    ...sharedOf(item),
    type: 'experience',
    matter: item.matter,
    kind: item.kind,
    pinned: false,
    severity: null,
    guess: false,
    foreign: false,
    title: '',
    changed: item.changed,
    links: [],
  }
}

export function failure(action: string, stderr: string): Error {
  const said = stderr.trim()
  return new Error(said === '' ? `brain ${action} failed` : said)
}

// Everything the brain holds. Throws when the command fails, with what it said, or when it answers
// in a form this app does not know.
export async function readBrain(transport: Transport): Promise<BrainList> {
  const result = await transport.cli('synapse', ['brain', 'list', '--format', 'json'])
  if (result.code !== 0) {
    if (result.stderr.includes('switched off')) return { state: 'off' }
    throw failure('list', result.stderr)
  }
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error('brain list did not answer JSON')
  }
  const parsed = listSchema.safeParse(json)
  if (!parsed.success) throw new Error('brain list answered a form this app does not know')
  const { pinned, fragments, experiences } = parsed.data
  return {
    state: 'ready',
    entries: [
      ...pinned.map((item) => fragmentEntry(item, true)),
      ...fragments.map((item) => fragmentEntry(item, false)),
      ...experiences.map(experienceEntry),
    ],
  }
}

export function isStand(entry: BrainEntry): boolean {
  return entry.type === 'experience' && entry.kind === 'stand'
}

function rankOf(entry: BrainEntry): number {
  if (isStand(entry)) return 0
  if (entry.pinned) return 1
  return entry.type === 'fragment' ? 2 : 3
}

// The entries that fit the query under their topics, without the topics that have none. The command
// gives the fragments with the last used first and the experiences with the newest first, and the
// sort keeps that order among entries of the same rank.
export function topicsOf(entries: readonly BrainEntry[], query: string): BrainTopic[] {
  const byTopic = new Map<string, BrainEntry[]>()
  for (const entry of entries) {
    const searched = [entry.text, entry.matter, ...entry.cues.map((cue) => cue.words)].join('\n')
    if (!matchesQuery(searched, query)) continue
    const held = byTopic.get(entry.topic)
    if (held === undefined) byTopic.set(entry.topic, [entry])
    else held.push(entry)
  }
  return [...byTopic]
    .map(([topic, held]) => ({
      topic,
      label: topicLabel(topic),
      entries: held.sort((a, b) => rankOf(a) - rankOf(b)),
    }))
    .sort((a, b) => b.entries.length - a.entries.length || a.label.localeCompare(b.label))
}

// What a topic is called. What has none is everywhere.
export function topicLabel(topic: string): string {
  return topic === '' ? 'everywhere' : topic
}

// How a tab names the entry it shows. Where a topic stands gets a new id each time it is written, every
// few turns while somebody works on it, so its tab goes by the topic and always shows the last one.
export function addressOf(entry: BrainEntry): string {
  return isStand(entry) ? `stand:${entry.topic}` : entry.id
}

export function entryAt(entries: readonly BrainEntry[], address: string): BrainEntry | undefined {
  return entries.find((entry) => addressOf(entry) === address)
}

// What the tab of the entry is called. All topics have one that says where they stand.
export function tabTitleOf(entry: BrainEntry): string {
  if (!isStand(entry)) return lineOf(entry)
  return entry.topic === '' ? 'Where things stand' : `Where ${entry.topic} stands`
}

// What the line of the entry says in the list.
export function lineOf(entry: BrainEntry): string {
  if (isStand(entry)) return 'Where it stands'
  return entry.type === 'experience' ? entry.matter : entry.text
}

// The day a fragment was made or an experience last changed, '' when it is not known.
export function dayOf(entry: BrainEntry): string {
  return (entry.type === 'fragment' ? entry.made : entry.changed).slice(0, 10)
}

export function sourceOf(entry: BrainEntry): BrainSource {
  if (entry.source === '') return { kind: 'none' }
  const [, harness, id] = /^episode ([^:]*):(.*)$/.exec(entry.source) ?? []
  if (harness === undefined || id === undefined) return { kind: 'note', path: entry.source }
  return { kind: 'session', harness, id, day: dayOf(entry) }
}

async function change(
  transport: Transport,
  action: 'pin' | 'unpin' | 'forget',
  id: string,
): Promise<void> {
  const result = await transport.cli('synapse', ['brain', action, id])
  if (result.code !== 0) throw failure(action, result.stderr)
}

export function pinEntry(transport: Transport, id: string, pin: boolean): Promise<void> {
  return change(transport, pin ? 'pin' : 'unpin', id)
}

export function forgetEntry(transport: Transport, id: string): Promise<void> {
  return change(transport, 'forget', id)
}

// The topics that are open in the panel, kept in the browser. None is open when nothing is kept or
// what is kept cannot be read.
const OPEN_TOPICS_KEY = 'synapse-desktop.brain-topics'

export function readOpenTopics(storage: Pick<Storage, 'getItem'>): ReadonlySet<string> {
  try {
    const kept: unknown = JSON.parse(storage.getItem(OPEN_TOPICS_KEY) ?? '[]')
    const parsed = z.array(z.string()).safeParse(kept)
    return new Set(parsed.success ? parsed.data : [])
  } catch {
    return new Set()
  }
}

export function writeOpenTopics(
  storage: Pick<Storage, 'setItem'>,
  open: ReadonlySet<string>,
): void {
  try {
    storage.setItem(OPEN_TOPICS_KEY, JSON.stringify([...open]))
  } catch {
    // The choice is only a convenience.
  }
}
