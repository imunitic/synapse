// Which topic has which place on the map of the brain. A topic keeps its place while it holds
// something, so that the map looks the same from one day to the next.

import { z } from 'zod'
import type { BrainEntry } from './brain.ts'

// A region of the map: one topic, or one of the two that gather entries.
export type RegionKey = 'everywhere' | 'others' | `topic:${string}`

// Which of the seven places a topic, or the others, has. By `RegionKey`.
export type Places = Readonly<Record<string, number>>

const PLACE_COUNT = 7

interface Topic {
  key: RegionKey
  name: string
  count: number
  // When its first entry was made, Infinity when that is not known.
  appeared: number
}

function namedTopics(entries: readonly BrainEntry[]): Topic[] {
  const topics = new Map<string, Topic>()
  for (const { topic: name, made } of entries) {
    if (name === '') continue
    const topic = topics.get(name) ?? {
      key: `topic:${name}` as const,
      name,
      count: 0,
      appeared: Infinity,
    }
    const time = Date.parse(made)
    topic.count += 1
    if (time < topic.appeared) topic.appeared = time
    topics.set(name, topic)
  }
  return [...topics.values()]
}

function byAppearance(a: Topic, b: Topic): number {
  if (a.appeared !== b.appeared) return a.appeared < b.appeared ? -1 : 1
  return a.name < b.name ? -1 : 1
}

// Up to seven topics have a place each. Of more, the six largest have one and the rest share
// "others", which takes a place like a topic.
export function assignPlaces(before: Places, entries: readonly BrainEntry[]): Places {
  const topics = namedTopics(entries).sort(byAppearance)
  const hasPlace = ({ key }: Topic) => Object.hasOwn(before, key)
  let shown: RegionKey[] = topics.map(({ key }) => key)
  if (topics.length > PLACE_COUNT) {
    const largest = topics
      .toSorted((a, b) => b.count - a.count || Number(hasPlace(b)) - Number(hasPlace(a)))
      .slice(0, PLACE_COUNT - 1)
    shown = [...largest.sort(byAppearance).map(({ key }) => key), 'others']
  }

  const places: Record<string, number> = {}
  const free = new Set(Array.from({ length: PLACE_COUNT }, (_, place) => place))
  for (const key of shown) {
    const place = before[key]
    if (place !== undefined && free.delete(place)) places[key] = place
  }
  for (const key of shown) {
    if (Object.hasOwn(places, key)) continue
    const place = Math.min(...free)
    free.delete(place)
    places[key] = place
  }
  return places
}

// A topic without a place is in "others", or in "everywhere" while there are no others.
export function regionOfTopic(places: Places, topic: string): RegionKey {
  if (topic === '') return 'everywhere'
  const key: RegionKey = `topic:${topic}`
  if (Object.hasOwn(places, key)) return key
  return Object.hasOwn(places, 'others') ? 'others' : 'everywhere'
}

const PLACES_KEY = 'synapse-desktop.brain-places'

const placesSchema = z.record(
  z.string(),
  z
    .number()
    .int()
    .min(0)
    .max(PLACE_COUNT - 1),
)

// The places kept in the browser, none when nothing is kept or what is kept cannot be read.
export function readPlaces(storage: Pick<Storage, 'getItem'>): Places {
  try {
    const parsed = placesSchema.safeParse(JSON.parse(storage.getItem(PLACES_KEY) ?? '{}'))
    return parsed.success ? parsed.data : {}
  } catch {
    return {}
  }
}

// Keeps the places of the topics.
export function writePlaces(storage: Pick<Storage, 'setItem'>, places: Places): void {
  try {
    storage.setItem(PLACES_KEY, JSON.stringify(places))
  } catch {
    // Without it the topics only get their places anew the next time.
  }
}
