// The personality, as `synapse personality show` gives it, and the sentences the app says about it.
// The command works out every state, span and count. Nothing here changes the personality.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'

// A session a trait showed in, and when.
export interface Sighting {
  at: string
  harness: string
  session: string
}

// A time in the personality. `to` is null while it lasts.
export interface Span {
  from: string
  to: string | null
}

// A trait, or the seed, with everything that happened to it.
export interface Trait {
  id: string
  text: string
  state: 'in' | 'on_the_way' | 'left'
  // '' for a trait that has not entered yet.
  entered: string
  // How often it showed, as it counts now. A reset can make it less than there are sightings.
  sessions: number
  days: number
  lastShown: string
  sightings: Sighting[]
  spans: Span[]
}

// The character of today and how it came to be.
export interface Personality {
  // How many places there are, and what a trait needs to enter.
  limits: { places: number; sessions: number; days: number }
  evict: 'oldest' | 'random'
  // The id of what leaves when another trait enters, null when that is not known or nothing has to.
  nextToGo: string | null
  seed: Trait
  // Those that are in, then those on the way, then those that left.
  traits: Trait[]
  // `to` is null for a reset to the seed, else the day it went back to.
  resets: { at: string; to: string | null }[]
}

// The personality, that there is none yet, or the setting that switches it off.
export type PersonalityRead =
  | { state: 'off'; setting: string }
  | { state: 'none' }
  | { state: 'ready'; personality: Personality }

const traitSchema = z
  .object({
    id: z.string(),
    text: z.string(),
    state: z.enum(['in', 'on_the_way', 'left']),
    entered: z.string(),
    sessions: z.number(),
    days: z.number(),
    last_shown: z.string(),
    sightings: z.array(z.object({ at: z.string(), harness: z.string(), session: z.string() })),
    spans: z.array(z.object({ from: z.string(), to: z.string().nullable() })),
  })
  .transform(({ last_shown, ...rest }): Trait => ({ ...rest, lastShown: last_shown }))

const personalitySchema = z.object({
  format: z.literal('synapse-personality/v1'),
  limits: z.object({ places: z.number(), sessions: z.number(), days: z.number() }),
  evict: z.enum(['oldest', 'random']),
  next_to_go: z.string().nullable(),
  seed: traitSchema.nullable(),
  traits: z.array(traitSchema),
  resets: z.array(z.object({ at: z.string(), to: z.string().nullable() })),
})

// The personality and its history. Throws when the command fails, with what it said, or when it
// answers in a form this app does not know.
export async function readPersonality(transport: Transport): Promise<PersonalityRead> {
  const result = await transport.cli('synapse', ['personality', 'show', '--format', 'json'])
  if (result.code !== 0) {
    const setting = /switched off \((\w+)\)/.exec(result.stderr)?.[1]
    if (setting !== undefined) return { state: 'off', setting }
    const said = result.stderr.trim()
    throw new Error(said === '' ? 'personality show failed' : said)
  }
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error('personality show did not answer JSON')
  }
  const parsed = personalitySchema.safeParse(json)
  if (!parsed.success) {
    throw new Error('personality show answered a form this app does not know')
  }
  const { limits, evict, next_to_go: nextToGo, seed, traits, resets } = parsed.data
  if (seed === null) return { state: 'none' }
  return { state: 'ready', personality: { limits, evict, nextToGo, seed, traits, resets } }
}

// The seed and the traits in one list, the seed first.
export function withSeed(personality: Personality): Trait[] {
  return [personality.seed, ...personality.traits]
}

// What is on the way, the closest to entering first. The command gives the traits in this order, and
// the seed apart. A seed that left can be on its way back, and has its place among them.
export function onTheWay({ seed, traits, limits }: Personality): Trait[] {
  const coming = traits.filter(({ state }) => state === 'on_the_way')
  if (seed.state !== 'on_the_way') return coming
  const missing = ({ sessions, days }: Trait) =>
    Math.max(0, limits.sessions - sessions) + Math.max(0, limits.days - days)
  const seedGoesBefore = (trait: Trait) =>
    missing(seed) === missing(trait)
      ? Date.parse(seed.lastShown) > Date.parse(trait.lastShown)
      : missing(seed) < missing(trait)
  const place = coming.findIndex(seedGoesBefore)
  return coming.toSpliced(place === -1 ? coming.length : place, 0, seed)
}

// The day of a time, as the command counts days.
export function dayOf(time: string): string {
  return time.slice(0, 10)
}

function counted(count: number, noun: string): string {
  return `${String(count)} ${noun}${count === 1 ? '' : 's'}`
}

// How far a trait on the way has come.
export function progressText(trait: Trait, limits: Personality['limits']): string {
  const part = (count: number, limit: number, noun: string) =>
    `${String(Math.min(count, limit))} of ${counted(limit, noun)}`
  return `${part(trait.sessions, limits.sessions, 'session')}, ${part(trait.days, limits.days, 'day')}`
}

// How many places are taken.
export function placesText(personality: Personality): string {
  const taken = withSeed(personality).filter(({ state }) => state === 'in').length
  const seedIsIn = personality.seed.state === 'in'
  const places = `${String(taken)} of ${counted(personality.limits.places, 'place')}`
  if (taken === 1) return `${places} is taken${seedIsIn ? ', by the seed' : ''}`
  return `${places} are taken${seedIsIn ? ', one of them by the seed' : ''}`
}

// What a trait needs to enter.
export function enterText({ sessions, days }: Personality['limits']): string {
  return `A trait enters after it has shown in ${counted(sessions, 'session')} on ${counted(days, 'day')}.`
}

// How often a trait has shown, and when last.
export function shownText(trait: Trait): string {
  return `Shown in ${counted(trait.sessions, 'session')}, last on ${dayOf(trait.lastShown)}`
}
