// What the map of the brain says in words, so that nothing is told by light and colour alone.

import { entryAt, isStand, lineOf, topicLabel, type BrainEntry } from './brain.ts'
import type { Happening } from './brain-day.ts'
import type { BrainLayout } from './brain-layout.ts'
import { subjectOf, type Known, type Scene } from './brain-light.ts'

const MAX_LINE = 80

function counted(count: number, one: string): string {
  return `${count} ${one}${count === 1 ? '' : 's'}`
}

// "67 fragments, 2 intentions, 9 experiences, 6 topics", without the intentions when there are
// none. What has no topic is everywhere, which is none.
export function countsText(entries: readonly BrainEntry[]): string {
  const countOf = (type: BrainEntry['type']) =>
    entries.filter((entry) => entry.type === type).length
  const intentions = countOf('intention')
  const topics = new Set(entries.map((entry) => entry.topic).filter((topic) => topic !== ''))
  return [
    counted(countOf('fragment'), 'fragment'),
    ...(intentions === 0 ? [] : [counted(intentions, 'intention')]),
    counted(countOf('experience'), 'experience'),
    counted(topics.size, 'topic'),
  ].join(', ')
}

function quoted(text: string): string {
  return `“${text}”`
}

function cut(line: string): string {
  // By code points, so that no character is cut in two.
  const signs = [...line]
  return signs.length > MAX_LINE ? `${signs.slice(0, MAX_LINE).join('').trimEnd()}…` : line
}

function nameOf(entry: BrainEntry | undefined): string {
  if (entry === undefined) return 'something that is forgotten by now'
  if (!isStand(entry)) return quoted(cut(lineOf(entry)))
  return entry.topic === '' ? 'where things stand' : `where ${entry.topic} stands`
}

// One event in one line, without its time.
export function happeningText(
  { event }: Happening,
  happenings: readonly Happening[],
  known: Known,
): string {
  const named = (id: string) =>
    nameOf(entryAt(known.entries, subjectOf(id, event.topic, happenings, known).address))
  const phrase = () => {
    const woken = event.cue === '' ? '' : `, woken by ${quoted(event.cue)}`
    const cue = event.cue === '' ? 'a cue' : `the cue ${quoted(event.cue)}`
    switch (event.event) {
      case 'came_up':
        return `${named(event.id)} came up${woken}`
      case 'used':
        return `used ${named(event.id)}${woken}`
      case 'stopped':
        return `${named(event.id)} stopped a command`
      case 'asked':
        return `asked for ${quoted(event.query)}`
      case 'found_nothing':
        return `found nothing for ${quoted(event.query)}`
      case 'learned':
        return `learned ${named(event.id)}`
      case 'corrected':
        return `corrected ${named(event.id)} by ${named(event.other)}`
      case 'remembered':
        return `remembered ${named(event.id)}`
      case 'forgotten':
        return `forgot ${named(event.id)}`
      case 'done': {
        // The intention is gone, so the experience it became names it.
        const has = (id: string) => known.entries.some((entry) => entry.id === id)
        if (has(event.other)) return `finished ${named(event.other)}`
        return has(event.id) ? `finished ${named(event.id)}` : 'finished an intention'
      }
      case 'pinned':
        return `pinned ${named(event.id)}`
      case 'unpinned':
        return `unpinned ${named(event.id)}`
      case 'cue_added':
        return `${named(event.id)} got ${cue}`
      case 'cue_dropped':
        return `${named(event.id)} lost ${cue}`
      case 'joined':
        return `joined ${named(event.other)} into ${named(event.id)}`
      case 'linked':
        return `linked ${named(event.id)} with ${named(event.other)}`
      case 'unlinked':
        return `unlinked ${named(event.id)} from ${named(event.other)}`
      case 'slept':
        return 'slept'
      default:
        return event.event.replaceAll('_', ' ')
    }
  }
  return `${topicLabel(event.topic)}: ${phrase()}`
}

// What the picture is called for somebody who does not see it.
export function mapLabel(layout: BrainLayout, scene: Scene): string {
  const topics = layout.regions.map(({ label, count }) => `${label} with ${count}`)
  const layers = layout.layers
    .filter(({ count }) => count > 0)
    .map(({ label, count }) => `${label} with ${count}`)
  return [
    'Map of the brain.',
    ...(topics.length === 0 ? [] : [`Topics: ${topics.join(', ')}.`]),
    ...(layers.length === 0 ? [] : [`Layers: ${layers.join(', ')}.`]),
    `Lit: ${scene.points.size}.`,
  ].join(' ')
}
