import { describe, expect, it } from 'vitest'
import type { BrainEvent } from '../../shared/brain.ts'
import type { BrainEntry } from './brain.ts'
import type { Happening } from './brain-day.ts'
import { layoutOf } from './brain-layout.ts'
import { sceneAt, type Known } from './brain-light.ts'
import { assignPlaces } from './brain-regions.ts'
import { countsText, happeningText, mapLabel } from './brain-words.ts'
import { fakeEntry, fakeEvent } from './fake-brain.ts'

const T = Date.parse('2026-01-31T10:00:00Z')

const entry = (id: string, more: Partial<BrainEntry> = {}) =>
  fakeEntry(id, { topic: 'shop', made: '2026-01-31T10:00:00Z', ...more })

const knowing = (...entries: BrainEntry[]): Known => ({
  entries,
  seen: new Map(),
  forgotten: new Set(),
})
const DEPLOY = entry('f-1', { text: 'The deploy script needs a clean checkout.' })
const TAGS = entry('f-2', { text: 'Tags begin with a v.' })
const REVIEW = entry('e-1', {
  type: 'experience',
  kind: 'decision',
  matter: 'review of the export',
})
const STAND = entry('e-2', { type: 'experience', kind: 'stand' })
const KNOWN = knowing(DEPLOY, TAGS, REVIEW, STAND)

const happened = (event: string, more: Partial<BrainEvent> = {}): Happening => ({
  at: T,
  event: fakeEvent(event, { at: new Date(T).toISOString(), topic: 'shop', ...more }),
})
const textOf = (happening: Happening, known = KNOWN) => happeningText(happening, [happening], known)

describe('countsText', () => {
  it('counts fragments, experiences and topics, without everywhere', () => {
    const more = [entry('f-3', { topic: 'garden' }), entry('f-4', { topic: '' })]
    expect(countsText([...KNOWN.entries, ...more])).toBe('4 fragments, 2 experiences, 2 topics')
  })

  it('counts the intentions apart, and names them only when there are some', () => {
    const plan = entry('i-1', { type: 'intention', matter: 'tag the release' })
    expect(countsText([DEPLOY, plan, STAND])).toBe('1 fragment, 1 intention, 1 experience, 1 topic')
    expect(countsText([plan, { ...plan, id: 'i-2' }])).toBe(
      '0 fragments, 2 intentions, 0 experiences, 1 topic',
    )
  })

  it('has a singular for each', () => {
    expect(countsText([DEPLOY, STAND])).toBe('1 fragment, 1 experience, 1 topic')
    expect(countsText([])).toBe('0 fragments, 0 experiences, 0 topics')
  })
})

describe('happeningText', () => {
  it('names an intention by its matter', () => {
    const plan = entry('i-1', { type: 'intention', matter: 'tag the release' })
    expect(textOf(happened('stopped', { id: 'i-1' }), knowing(plan))).toBe(
      'shop: “tag the release” stopped a command',
    )
  })

  const deploy = '“The deploy script needs a clean checkout.”'
  const tags = '“Tags begin with a v.”'
  const cue = 'deploy script'
  const other = 'f-2'

  it.each<[string, Partial<BrainEvent>, string]>([
    ['came_up', { cue }, `${deploy} came up, woken by “deploy script”`],
    ['came_up', {}, `${deploy} came up`],
    ['used', { cue }, `used ${deploy}, woken by “deploy script”`],
    ['used', {}, `used ${deploy}`],
    ['stopped', { cue }, `${deploy} stopped a command`],
    ['asked', { id: '', query: 'invoice number' }, 'asked for “invoice number”'],
    ['found_nothing', { id: '', query: 'invoice' }, 'found nothing for “invoice”'],
    ['learned', {}, `learned ${deploy}`],
    ['corrected', { other }, `corrected ${deploy} by ${tags}`],
    ['remembered', { id: 'e-1' }, 'remembered “review of the export”'],
    ['forgotten', {}, `forgot ${deploy}`],
    ['pinned', {}, `pinned ${deploy}`],
    ['unpinned', {}, `unpinned ${deploy}`],
    ['cue_added', { cue }, `${deploy} got the cue “deploy script”`],
    ['cue_added', {}, `${deploy} got a cue`],
    ['cue_dropped', { cue }, `${deploy} lost the cue “deploy script”`],
    ['cue_dropped', {}, `${deploy} lost a cue`],
    ['joined', { other }, `joined ${tags} into ${deploy}`],
    ['linked', { other }, `linked ${deploy} with ${tags}`],
    ['unlinked', { other }, `unlinked ${deploy} from ${tags}`],
    ['slept', { id: '' }, 'slept'],
  ])('says %s with %j', (event, more, phrase) => {
    expect(textOf(happened(event, more))).toBe(`shop: ${phrase}`)
  })

  it('says everywhere when there is no topic', () => {
    expect(textOf(happened('slept', { id: '', topic: '' }))).toBe('everywhere: slept')
  })

  it('names what is gone without a text', () => {
    expect(textOf(happened('used', { id: 'f-9' }))).toBe(
      'shop: used something that is forgotten by now',
    )
    expect(textOf(happened('corrected', { id: 'f-9', other }))).toBe(
      `shop: corrected something that is forgotten by now by ${tags}`,
    )
  })

  it('names where a topic stands, also by an id it had before', () => {
    expect(textOf(happened('remembered', { id: 'e-2' }))).toBe('shop: remembered where shop stands')
    expect(textOf(happened('came_up', { id: 'e-0' }))).toBe('shop: where shop stands came up')
    const all = knowing(entry('e-5', { type: 'experience', kind: 'stand', topic: '' }))
    expect(textOf(happened('remembered', { id: 'e-5', topic: '' }), all)).toBe(
      'everywhere: remembered where things stand',
    )
  })

  it('cuts a text at 80 characters', () => {
    const learned = (text: string) => textOf(happened('learned'), knowing(entry('f-1', { text })))
    expect(learned('a'.repeat(80))).toBe(`shop: learned “${'a'.repeat(80)}”`)
    expect(learned('a'.repeat(81))).toBe(`shop: learned “${'a'.repeat(80)}…”`)
    expect(learned('🌱'.repeat(81))).toBe(`shop: learned “${'🌱'.repeat(80)}…”`)
  })

  it('shows an event it does not know as it is', () => {
    expect(textOf(happened('moved_to_front'))).toBe('shop: moved to front')
  })
})

describe('mapLabel', () => {
  const labelOf = (entries: BrainEntry[], happenings: Happening[]) => {
    const look = { now: T, past: false, speed: 1, calm: false }
    return mapLabel(
      layoutOf(entries, assignPlaces({}, entries)),
      sceneAt(happenings, knowing(...entries), look),
    )
  }

  it('says the topics and the layers that hold something, and how many points are lit', () => {
    const garden = entry('f-3', { topic: 'garden', made: '2026-01-31T11:00:00Z' })
    const lit = [happened('used'), happened('came_up', { id: 'f-2' })]
    expect(labelOf([...KNOWN.entries, garden], lit)).toBe(
      'Map of the brain. Topics: shop with 4, garden with 1. Layers: Lessons with 3, Experiences with 2. Lit: 2.',
    )
  })

  it('names everywhere when it holds something, and nothing of an empty brain', () => {
    expect(labelOf([entry('f-4', { topic: '' })], [])).toBe(
      'Map of the brain. Topics: everywhere with 1. Layers: Lessons with 1. Lit: 0.',
    )
    expect(labelOf([], [])).toBe('Map of the brain. Lit: 0.')
  })
})

describe('a done intention', () => {
  const done = happened('done', { id: 'i-1', other: 'e-1' })

  it('is named by the experience it became', () => {
    expect(textOf(done)).toBe('shop: finished “review of the export”')
  })

  it('is named by itself while the list still holds it, and else not at all', () => {
    const intention = entry('i-1', { type: 'intention', matter: 'order netting' })
    expect(textOf(done, knowing(intention))).toBe('shop: finished “order netting”')
    expect(textOf(done, knowing())).toBe('shop: finished an intention')
  })
})
