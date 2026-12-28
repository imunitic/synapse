// What lights up on the map of the brain at a time, after what happened in it.

import { addressOf, type BrainEntry } from './brain.ts'
import { forgottenIn, type Happening } from './brain-day.ts'
import { GLOW_MS } from './brain-glow.ts'

// How long a glow takes to go down to nothing.
export const FADE_MS = 3_600_000
// The short effects.
export const FLASH_MS = 1_200
export const WAVE_MS = 4_000
export const PULSE_MS = 4_000
export const SLEEP_MS = 10_000
export const GOING_MS = 2_000

const CAME_UP_GLOW = 0.6
const LINKED_GLOW = 0.35
// Until the list is read again after an experience was remembered, nobody knows which one it is.
const UNKNOWN_MS = 1_000
const FADING_DRAW_MS = 5_000

// What is known of the entries, the ones that are gone included.
export interface Known {
  entries: readonly BrainEntry[]
  // The address each id had in the lists read since the app began.
  seen: ReadonlyMap<string, string>
  // The ids that were forgotten, also after the day that is shown.
  forgotten: ReadonlySet<string>
}

// The entry that an event is about.
export interface Subject {
  address: string
  topic: string
  // The brain does not hold it now.
  gone: boolean
}

// Each from 0 to 1.
export interface PointLight {
  glow: number
  flash: number
  // It stopped a command, which glows red.
  stopped: boolean
}

// Something that fades out, or runs into the address `into`.
export interface Going {
  subject: Subject
  into: string | null
  progress: number
}

// The light of the map at one moment.
export interface Scene {
  // By address, only those with light.
  points: ReadonlyMap<string, PointLight>
  // The lit ones that are to be drawn as a point without a text.
  gone: readonly Subject[]
  going: readonly Going[]
  // By topic, how strong: from 0 up to 1 and down again.
  pulses: ReadonlyMap<string, number>
  // How far over the map it is, from 0 to 1.
  wave: number | null
  // How much of it is over, from 0 to 1. It stays 0 when less motion is asked for, so that the map
  // is dim and nothing moves.
  sleep: number | null
}

// The moment the scene is of, and how it is watched.
export interface Look {
  now: number
  // A time of the day was chosen, or the day plays.
  past: boolean
  // How many milliseconds of the day pass in one: 1, and more while it plays.
  speed: number
  // Less motion is asked for.
  calm: boolean
}

function isStandAddress(address: string): boolean {
  return address.startsWith('stand:')
}

// Looks up the subject of an event by its id and topic.
export type Find = (id: string, topic: string) => Subject

// The same as `subjectOf` for many ids, which looks through everything only once.
export function finderOf(happenings: readonly Happening[], known: Known): Find {
  const byId = new Map(known.entries.map((entry) => [entry.id, entry]))
  const held = new Set(known.entries.map(addressOf))
  const forgotten = forgottenIn(happenings)
  return (id, topic) => {
    const entry = byId.get(id)
    if (entry !== undefined) return { address: addressOf(entry), topic: entry.topic, gone: false }
    // Where a topic stands gets a new id each time it is written, without an event for the old one.
    const isOldStand = id.startsWith('e-') && !forgotten.has(id) && !known.forgotten.has(id)
    const address = known.seen.get(id) ?? (isOldStand ? `stand:${topic}` : id)
    return { address, topic, gone: !held.has(address) }
  }
}

// What the id of an event stands for on the map.
export function subjectOf(
  id: string,
  topic: string,
  happenings: readonly Happening[],
  known: Known,
): Subject {
  return finderOf(happenings, known)(id, topic)
}

// What an event lights a point with: a glow that goes down from `from`, 1 when it is not given.
interface Beam {
  from?: number
  flash?: boolean
  stopped?: boolean
}

interface Lit {
  subject: Subject
  from: number
  at: number
  flashAt: number | null
  stopped: boolean
}

// Works out the light of the map at the moment `look` names.
export function sceneAt(happenings: readonly Happening[], known: Known, look: Look): Scene {
  const { now, past, speed, calm } = look
  const find = finderOf(happenings, known)
  const ids = new Set(known.entries.map(({ id }) => id))
  const progressOf = (at: number, length: number) => (now - at) / (length * speed)

  const lit = new Map<string, Lit>()
  const going = new Map<string, Going>()
  const pulses = new Map<string, number>()
  let wave: number | null = null
  let sleep: number | null = null

  const pulse = (topic: string, at: number) => {
    const progress = progressOf(at, PULSE_MS)
    if (!calm && progress < 1) pulses.set(topic, Math.sin(Math.PI * progress))
  }
  const light = (
    subject: Subject,
    at: number,
    { from = 1, flash = false, stopped = false }: Beam,
  ) => {
    if (subject.gone && isStandAddress(subject.address)) {
      pulse(subject.topic, at)
      return
    }
    const before = lit.get(subject.address)
    going.delete(subject.address)
    lit.set(subject.address, {
      subject,
      from,
      at,
      flashAt: flash ? at : (before?.flashAt ?? null),
      stopped: stopped || (before !== undefined && before.stopped && at - before.at < GLOW_MS),
    })
  }
  const letGo = (subject: Subject, at: number, into: string | null) => {
    lit.delete(subject.address)
    const progress = progressOf(at, GOING_MS)
    if (!calm && progress < 1) going.set(subject.address, { subject, into, progress })
  }

  const longest = Math.max(FADE_MS, SLEEP_MS * speed)
  const current = happenings
    .filter(({ at }) => at <= now && now - at < longest)
    .sort((a, b) => a.at - b.at)
  for (const { event, at } of current) {
    const subject = () => find(event.id, event.topic)
    const other = () => find(event.other, event.topic)
    switch (event.event) {
      case 'came_up':
        light(subject(), at, { from: CAME_UP_GLOW })
        break
      case 'used':
      case 'learned':
        light(subject(), at, { flash: true })
        break
      case 'stopped':
        light(subject(), at, { stopped: true })
        break
      case 'remembered': {
        const isKnown = ids.has(event.id) || known.seen.has(event.id)
        if (!isKnown && now - at < UNKNOWN_MS) break
        const written = subject()
        if (isStandAddress(written.address)) pulse(written.topic, at)
        else light(written, at, { flash: true })
        break
      }
      case 'corrected':
        letGo(subject(), at, null)
        light(other(), at, { flash: true })
        break
      case 'joined':
        letGo(other(), at, subject().address)
        break
      case 'forgotten':
        letGo(subject(), at, null)
        break
      case 'done': {
        // Without experiences nothing comes of it.
        const made = event.other === '' ? null : other()
        // Until the list is read again the new experience looks like an earlier stand.
        const isUnread = made !== null && isStandAddress(made.address)
        letGo(subject(), at, made === null ? null : isUnread ? event.other : made.address)
        if (made !== null && !isUnread) light(made, at, { flash: true })
        break
      }
      case 'asked':
      case 'found_nothing': {
        const progress = progressOf(at, WAVE_MS)
        if (!calm && progress < 1) wave = progress
        break
      }
      case 'slept': {
        const progress = progressOf(at, SLEEP_MS)
        if (progress < 1) sleep = calm ? 0 : progress
        break
      }
    }
  }

  const points = new Map<string, PointLight>()
  const gone: Subject[] = []
  for (const [address, { subject, from, at, flashAt, stopped }] of lit) {
    if (subject.gone && !past) continue
    const glow = from * Math.max(0, 1 - (now - at) / FADE_MS)
    const flash = calm || flashAt === null ? 0 : Math.max(0, 1 - progressOf(flashAt, FLASH_MS))
    if (glow === 0 && flash === 0) continue
    points.set(address, { glow, flash, stopped })
    if (subject.gone) gone.push(subject)
  }
  addLinked(points, known.entries)
  return { points, gone, going: [...going.values()], pulses, wave, sleep }
}

// Lets what is linked to a glowing point glow faintly. That light does not go on to the next link.
function addLinked(points: Map<string, PointLight>, entries: readonly BrainEntry[]): void {
  const addresses = new Map(entries.map((entry) => [entry.id, addressOf(entry)]))
  const own = new Map(points)
  const share = (from: string, to: string) => {
    const glow = LINKED_GLOW * (own.get(from)?.glow ?? 0)
    const light = points.get(to) ?? { glow: 0, flash: 0, stopped: false }
    if (glow > light.glow) points.set(to, { ...light, glow })
  }
  for (const entry of entries) {
    for (const id of entry.links) {
      const other = addresses.get(id)
      if (other === undefined) continue
      share(addressOf(entry), other)
      share(other, addressOf(entry))
    }
  }
}

const GLOWING: ReadonlySet<string> = new Set([
  'came_up',
  'used',
  'stopped',
  'learned',
  'corrected',
  'remembered',
  'done',
])

const EFFECT_MS: Readonly<Record<string, number>> = {
  used: FLASH_MS,
  learned: FLASH_MS,
  corrected: GOING_MS,
  remembered: PULSE_MS,
  asked: WAVE_MS,
  found_nothing: WAVE_MS,
  joined: GOING_MS,
  forgotten: GOING_MS,
  done: GOING_MS,
  slept: SLEEP_MS,
}

function effectLength({ event }: Happening, calm: boolean): number {
  if (calm) return event.event === 'slept' ? SLEEP_MS : 0
  const length = EFFECT_MS[event.event] ?? 0
  // An experience can be an earlier version of where its topic stands, whose region pulses.
  const canPulse = GLOWING.has(event.event) && event.id.startsWith('e-')
  return canPulse ? Math.max(length, PULSE_MS) : length
}

// How long until the map has to be drawn again: 0 for the next frame, null for not at all. A chosen
// time stands still, and so does its light.
export function nextDrawIn(happenings: readonly Happening[], look: Look): number | null {
  const { now, past, speed, calm } = look
  if (past && speed === 1) return null
  const begun = happenings.filter(({ at }) => at <= now)
  if (begun.some((happening) => now - happening.at < effectLength(happening, calm) * speed)) {
    return 0
  }
  const isFading = begun.some(({ event, at }) => GLOWING.has(event.event) && now - at < FADE_MS)
  return isFading ? FADING_DRAW_MS : null
}

const LIT: ReadonlySet<string> = new Set(['came_up', 'used', 'stopped'])

// The last one up to `now` that came up, was used or stopped a command.
export function lastLit(happenings: readonly Happening[], now: number): Happening | null {
  return happenings.reduce<Happening | null>((last, happening) => {
    if (happening.at > now || !LIT.has(happening.event.event)) return last
    return last === null || happening.at >= last.at ? happening : last
  }, null)
}
