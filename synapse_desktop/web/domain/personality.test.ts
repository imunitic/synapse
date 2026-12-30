import { describe, expect, it } from 'vitest'
import type { CliResult } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import {
  dayOf,
  enterText,
  onTheWay,
  placesText,
  progressText,
  readPersonality,
  shownText,
  withSeed,
  type Personality,
  type Trait,
} from './personality.ts'

function answering(result: Partial<CliResult>) {
  const calls: unknown[][] = []
  const transport = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
    cli: (binary, args) => {
      calls.push([binary, ...args])
      return { code: 0, stdout: '', stderr: '', ...result }
    },
  })
  return { transport, calls }
}

// As `synapse personality show --format json` prints it.
const printed = {
  format: 'synapse-personality/v1',
  limits: { places: 12, sessions: 3, days: 3 },
  evict: 'oldest',
  next_to_go: null,
  seed: {
    id: 'p-0a1b2c3d',
    text: 'Curious and dry.',
    state: 'in',
    entered: '2026-01-05T10:00:00Z',
    sessions: 0,
    days: 0,
    last_shown: '2026-01-05T12:00:00Z',
    sightings: [],
    spans: [{ from: '2026-01-05T10:00:00Z', to: null }],
  },
  traits: [
    {
      id: 'p-1a2b3c4d',
      text: 'Ends a long day with a pun.',
      state: 'on_the_way',
      entered: '',
      sessions: 1,
      days: 1,
      last_shown: '2026-01-06T10:00:00Z',
      sightings: [{ at: '2026-01-06T10:00:00Z', harness: 'claude', session: 's1' }],
      spans: [],
    },
  ],
  resets: [
    { at: '2026-01-05T12:00:00Z', to: null },
    { at: '2026-01-08T12:00:00Z', to: '2026-01-07' },
  ],
}

function trait(more: Partial<Trait> = {}): Trait {
  return {
    id: 'p-00000001',
    text: 'Names the birds outside.',
    state: 'in',
    entered: '2026-01-07T10:00:00Z',
    sessions: 4,
    days: 3,
    lastShown: '2026-01-10T10:00:00Z',
    sightings: [],
    spans: [],
    ...more,
  }
}

const limits = { places: 12, sessions: 3, days: 3 }

function personality(more: Partial<Personality> = {}): Personality {
  return {
    limits,
    evict: 'oldest',
    nextToGo: null,
    seed: trait({ id: 'p-seed' }),
    traits: [],
    resets: [],
    ...more,
  }
}

describe('reading the personality', () => {
  it('reads the whole answer', async () => {
    const { transport, calls } = answering({ stdout: `${JSON.stringify(printed)}\n` })
    expect(await readPersonality(transport)).toEqual({
      state: 'ready',
      personality: {
        limits: { places: 12, sessions: 3, days: 3 },
        evict: 'oldest',
        nextToGo: null,
        seed: {
          id: 'p-0a1b2c3d',
          text: 'Curious and dry.',
          state: 'in',
          entered: '2026-01-05T10:00:00Z',
          sessions: 0,
          days: 0,
          lastShown: '2026-01-05T12:00:00Z',
          sightings: [],
          spans: [{ from: '2026-01-05T10:00:00Z', to: null }],
        },
        traits: [
          {
            id: 'p-1a2b3c4d',
            text: 'Ends a long day with a pun.',
            state: 'on_the_way',
            entered: '',
            sessions: 1,
            days: 1,
            lastShown: '2026-01-06T10:00:00Z',
            sightings: [{ at: '2026-01-06T10:00:00Z', harness: 'claude', session: 's1' }],
            spans: [],
          },
        ],
        resets: printed.resets,
      },
    })
    expect(calls).toEqual([['synapse', 'personality', 'show', '--format', 'json']])
  })

  it('reads what goes next', async () => {
    const { transport } = answering({
      stdout: JSON.stringify({ ...printed, next_to_go: 'p-0a1b2c3d' }),
    })
    expect(await readPersonality(transport)).toMatchObject({
      personality: { nextToGo: 'p-0a1b2c3d' },
    })
  })

  it('says that there is none yet', async () => {
    const { transport } = answering({
      stdout: JSON.stringify({ ...printed, seed: null, traits: [], resets: [] }),
    })
    expect(await readPersonality(transport)).toEqual({ state: 'none' })
  })

  it.each(['SYNAPSE_BRAIN', 'SYNAPSE_PERSONALITY'])(
    'says that %s switches it off',
    async (setting) => {
      const { transport } = answering({ code: 1, stderr: `error: switched off (${setting})\n` })
      expect(await readPersonality(transport)).toEqual({ state: 'off', setting })
    },
  )

  it('throws what the command said when it fails', async () => {
    const said = answering({ code: 1, stderr: 'error: personality.jsonl cannot be read\n' })
    await expect(readPersonality(said.transport)).rejects.toThrow(
      'error: personality.jsonl cannot be read',
    )
    const silent = answering({ code: 1 })
    await expect(readPersonality(silent.transport)).rejects.toThrow('personality show failed')
  })

  it('throws when the answer is no JSON or has another form', async () => {
    const noJson = answering({ stdout: 'Curious and dry.' })
    await expect(readPersonality(noJson.transport)).rejects.toThrow(
      'personality show did not answer JSON',
    )
    const other = answering({
      stdout: JSON.stringify({ ...printed, format: 'synapse-personality/v2' }),
    })
    await expect(readPersonality(other.transport)).rejects.toThrow(
      'personality show answered a form this app does not know',
    )
  })
})

describe('what is said about the personality', () => {
  it('lists the seed before the traits', () => {
    const all = withSeed(personality({ traits: [trait({ id: 'p-a' }), trait({ id: 'p-b' })] }))
    expect(all.map(({ id }) => id)).toEqual(['p-seed', 'p-a', 'p-b'])
  })

  it('lists what is on the way, a seed on its way back at its place by what is missing', () => {
    const coming = (id: string, sessions: number, days: number, lastShown: string) =>
      trait({ id, state: 'on_the_way', sessions, days, lastShown })
    const traits = [
      trait({ id: 'p-in' }),
      coming('p-near', 2, 2, '2026-01-08T10:00:00Z'),
      coming('p-far', 1, 1, '2026-01-09T10:00:00Z'),
      trait({ id: 'p-left', state: 'left' }),
    ]
    const ids = (seed: Trait) => onTheWay(personality({ traits, seed })).map(({ id }) => id)

    expect(ids(trait({ id: 'p-seed' }))).toEqual(['p-near', 'p-far'])
    expect(ids(coming('p-seed', 3, 2, '2026-01-07T10:00:00Z'))).toEqual([
      'p-seed',
      'p-near',
      'p-far',
    ])
    expect(ids(coming('p-seed', 2, 1, '2026-01-10T10:00:00Z'))).toEqual([
      'p-near',
      'p-seed',
      'p-far',
    ])
    // As much is missing as for the last one: the one that showed last comes first.
    expect(ids(coming('p-seed', 1, 1, '2026-01-10T10:00:00Z'))).toEqual([
      'p-near',
      'p-seed',
      'p-far',
    ])
    expect(ids(coming('p-seed', 1, 1, '2026-01-06T10:00:00Z'))).toEqual([
      'p-near',
      'p-far',
      'p-seed',
    ])
  })

  it('takes the day from a time as it is written', () => {
    expect(dayOf('2026-01-10T23:59:00Z')).toBe('2026-01-10')
  })

  it('says how far a trait has come, never over the limit', () => {
    expect(progressText(trait({ sessions: 2, days: 1 }), limits)).toBe(
      '2 of 3 sessions, 1 of 3 days',
    )
    expect(progressText(trait({ sessions: 5, days: 2 }), limits)).toBe(
      '3 of 3 sessions, 2 of 3 days',
    )
  })

  it('says how many places are taken, and whether the seed has one', () => {
    const traits = [
      ...['p-a', 'p-b', 'p-c', 'p-d'].map((id) => trait({ id })),
      trait({ id: 'p-e', state: 'on_the_way' }),
      trait({ id: 'p-f', state: 'left' }),
    ]
    const left = trait({ id: 'p-seed', state: 'left' })
    expect(placesText(personality({ traits }))).toBe(
      '5 of 12 places are taken, one of them by the seed',
    )
    expect(placesText(personality({ traits, seed: left }))).toBe('4 of 12 places are taken')
    expect(placesText(personality())).toBe('1 of 12 places is taken, by the seed')
  })

  it('says what a trait needs to enter, with the limits of the answer', () => {
    expect(enterText(limits)).toBe('A trait enters after it has shown in 3 sessions on 3 days.')
    expect(enterText({ places: 12, sessions: 4, days: 2 })).toBe(
      'A trait enters after it has shown in 4 sessions on 2 days.',
    )
  })

  it('says how often a trait has shown, and when last', () => {
    expect(shownText(trait())).toBe('Shown in 4 sessions, last on 2026-01-10')
    expect(shownText(trait({ sessions: 1 }))).toBe('Shown in 1 session, last on 2026-01-10')
  })
})
