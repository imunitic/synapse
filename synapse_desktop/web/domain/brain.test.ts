import { describe, expect, it } from 'vitest'
import type { CliResult } from '../../shared/transport.ts'
import {
  addressOf,
  entryAt,
  forgetEntry,
  iconOf,
  lineOf,
  pinEntry,
  readBrain,
  readOpenTopics,
  sourceOf,
  tabTitleOf,
  topicsOf,
  writeOpenTopics,
  type BrainEntry,
} from './brain.ts'
import { fakeEntry as entry } from './fake-brain.ts'
import { fakeTransport } from './fake-transport.ts'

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

const experience = (id: string, more: Partial<BrainEntry> = {}) =>
  entry(id, { type: 'experience', kind: 'happened', matter: `The matter of ${id}`, ...more })

const idsOf = (entries: readonly BrainEntry[]) => entries.map(({ id }) => id)

// As `synapse brain list --format json` prints them.
const shared = {
  topic: 'orchard',
  private: false,
  made: '2026-01-05T10:00:00Z',
  uses: 0,
  last_used: '',
  last_woken: null,
  certainty: { level: 'check_first', why: 'learned once' },
}
const printed = {
  format: 'synapse-brain/v1',
  pinned: [
    {
      ...shared,
      id: 'f-00000001',
      text: 'Never prune the plums in winter.',
      source: 'notes/Plums.md',
      title: 'Plums',
      tested: '',
      version: '',
      foreign: false,
      guess: false,
      triggers: [],
      links: [],
      severity: 'ask',
    },
  ],
  fragments: [
    {
      ...shared,
      id: 'f-00000002',
      text: 'Water the plums first.',
      source: 'episode claude:session-1',
      title: '',
      tested: '',
      version: '',
      foreign: true,
      guess: true,
      triggers: [
        {
          id: 't-00000001',
          terms: ['plum', 'water'],
          state: 'any',
          origin: null,
          fired: 3,
          helped: 1,
        },
      ],
      links: ['f-00000001'],
      uses: 2,
      last_used: '2026-01-06T09:00:00Z',
      last_woken: { at: '2026-01-06T08:59:00Z', cue: 'plum water' },
    },
  ],
  intentions: [
    {
      ...shared,
      id: 'i-00000001',
      matter: 'Order netting',
      text: 'Order bird netting.',
      source: 'episode claude:session-3',
      first_day: '2026-03-01',
      last_day: '2026-04-30',
      command: 'order send',
      triggers: [],
    },
  ],
  experiences: [
    {
      ...shared,
      id: 'e-00000001',
      kind: 'happened',
      matter: 'Kiln trial',
      text: 'Tried the new kiln.',
      private: true,
      source: 'episode codex:session-2',
      changed: '2026-01-07T10:00:00Z',
      days: ['2026-01-07'],
      candidate: false,
      triggers: [],
    },
  ],
  contradictions: [],
  gaps: [],
}

describe('reading the brain', () => {
  it('reads the pinned fragments, the others and the experiences', async () => {
    const { transport, calls } = answering({ stdout: `${JSON.stringify(printed)}\n` })
    const certainty = { level: 'check_first', why: 'learned once' }
    expect(await readBrain(transport)).toEqual({
      state: 'ready',
      entries: [
        entry('f-00000001', {
          text: 'Never prune the plums in winter.',
          pinned: true,
          severity: 'ask',
          source: 'notes/Plums.md',
          title: 'Plums',
          made: '2026-01-05T10:00:00Z',
          certainty,
        }),
        entry('f-00000002', {
          text: 'Water the plums first.',
          guess: true,
          foreign: true,
          source: 'episode claude:session-1',
          made: '2026-01-05T10:00:00Z',
          cues: [{ id: 't-00000001', words: 'plum water', state: 'any', fired: 3, helped: 1 }],
          links: ['f-00000001'],
          uses: 2,
          lastUsed: '2026-01-06T09:00:00Z',
          lastWoken: { at: '2026-01-06T08:59:00Z', cue: 'plum water' },
          certainty,
        }),
        entry('i-00000001', {
          type: 'intention',
          matter: 'Order netting',
          text: 'Order bird netting.',
          source: 'episode claude:session-3',
          made: '2026-01-05T10:00:00Z',
          firstDay: '2026-03-01',
          lastDay: '2026-04-30',
          command: 'order send',
          certainty,
        }),
        experience('e-00000001', {
          text: 'Tried the new kiln.',
          matter: 'Kiln trial',
          private: true,
          source: 'episode codex:session-2',
          made: '2026-01-05T10:00:00Z',
          changed: '2026-01-07T10:00:00Z',
          certainty,
        }),
      ],
    })
    expect(calls).toEqual([['synapse', 'brain', 'list', '--format', 'json']])
  })

  it('is off when the command says that it is switched off', async () => {
    const { transport } = answering({
      code: 1,
      stderr: 'synapse brain: switched off (SYNAPSE_BRAIN)\n',
    })
    expect(await readBrain(transport)).toEqual({ state: 'off' })
  })

  it('throws what any other failure said', async () => {
    const said = answering({ code: 1, stderr: 'synapse brain: the record cannot be read\n' })
    await expect(readBrain(said.transport)).rejects.toThrow(
      'synapse brain: the record cannot be read',
    )
    const silent = answering({ code: 1 })
    await expect(readBrain(silent.transport)).rejects.toThrow('brain list failed')
  })

  it('refuses an answer in a form it does not know', async () => {
    const text = answering({ stdout: 'the brain is empty\n' })
    await expect(readBrain(text.transport)).rejects.toThrow('did not answer JSON')
    const other = answering({ stdout: JSON.stringify({ ...printed, format: 'synapse-brain/v2' }) })
    await expect(readBrain(other.transport)).rejects.toThrow('a form this app does not know')
  })
})

describe('the topics', () => {
  it('come with the largest first and then by name', () => {
    const topics = topicsOf(
      [
        entry('f-1', { topic: 'pottery' }),
        entry('f-2', { topic: '' }),
        entry('f-3', { topic: 'garden' }),
        entry('f-4', { topic: 'orchard' }),
        entry('f-5', { topic: 'orchard' }),
      ],
      '',
    )
    expect(topics.map(({ topic, label }) => [topic, label])).toEqual([
      ['orchard', 'orchard'],
      ['', 'everywhere'],
      ['garden', 'garden'],
      ['pottery', 'pottery'],
    ])
  })

  it('hold the stand, the pinned, the other fragments and the other experiences', () => {
    const [topic] = topicsOf(
      [
        experience('e-new'),
        experience('e-old'),
        entry('f-last-used'),
        entry('f-before'),
        entry('f-pinned', { pinned: true }),
        experience('e-stand', { kind: 'stand', matter: '' }),
      ],
      '',
    )
    expect(idsOf(topic?.entries ?? [])).toEqual([
      'e-stand',
      'f-pinned',
      'f-last-used',
      'f-before',
      'e-new',
      'e-old',
    ])
  })

  it('are searched by every word in the text, the matter and the cues', () => {
    const cue = { id: 't-1', words: 'new Release', state: 'any', fired: 0, helped: 0 }
    const entries = [
      entry('f-text', { text: 'Tag the release.' }),
      experience('e-matter', { matter: 'Release of the tag', topic: 'pottery' }),
      entry('f-cue', { text: 'Tag it.', cues: [cue] }),
      entry('f-one-word', { text: 'Tag the plums.', topic: 'garden' }),
    ]
    const found = topicsOf(entries, ' RELEASE  tag ')
    expect(found.map(({ topic, entries }) => [topic, idsOf(entries)])).toEqual([
      ['orchard', ['f-text', 'f-cue']],
      ['pottery', ['e-matter']],
    ])
    expect(topicsOf(entries, 'kiln')).toEqual([])
  })
})

describe('an entry', () => {
  it('has a line of its own kind', () => {
    expect(lineOf(entry('f-1', { text: 'Water first.' }))).toBe('Water first.')
    expect(lineOf(experience('e-1', { matter: 'Kiln trial' }))).toBe('Kiln trial')
    expect(lineOf(experience('e-2', { kind: 'stand', matter: '' }))).toBe('Where it stands')
  })

  it('has an icon of its own kind', () => {
    expect(iconOf(experience('e-1', { kind: 'stand', matter: '' }))).toBe('stand')
    expect(iconOf(experience('e-2'))).toBe('experience')
    expect(iconOf(entry('i-1', { type: 'intention' }))).toBe('intention')
    expect(iconOf(entry('f-1', { pinned: true }))).toBe('pinned')
    expect(iconOf(entry('f-2'))).toBe('fragment')
  })

  it('comes from a note, a session or nowhere', () => {
    expect(sourceOf(entry('f-1', { source: 'notes/Plums: a list.md' }))).toEqual({
      kind: 'note',
      path: 'notes/Plums: a list.md',
    })
    const times = { made: '2026-01-05T10:00:00Z', changed: '2026-01-07T10:00:00Z' }
    const source = 'episode claude:session-1'
    expect(sourceOf(entry('f-2', { source, ...times }))).toEqual({
      kind: 'session',
      harness: 'claude',
      id: 'session-1',
      day: '2026-01-05',
    })
    expect(sourceOf(experience('e-1', { source, ...times }))).toEqual({
      kind: 'session',
      harness: 'claude',
      id: 'session-1',
      day: '2026-01-07',
    })
    expect(sourceOf(entry('f-3'))).toEqual({ kind: 'none' })
  })

  it('is pinned, unpinned and forgotten by its id', async () => {
    const { transport, calls } = answering({})
    await pinEntry(transport, 'f-00000001', true)
    await pinEntry(transport, 'f-00000001', false)
    await forgetEntry(transport, 'e-00000001')
    expect(calls).toEqual([
      ['synapse', 'brain', 'pin', 'f-00000001'],
      ['synapse', 'brain', 'unpin', 'f-00000001'],
      ['synapse', 'brain', 'forget', 'e-00000001'],
    ])
  })

  it('throws what a refused change said', async () => {
    const { transport } = answering({ code: 1, stderr: 'synapse brain: unpin it first\n' })
    await expect(forgetEntry(transport, 'f-00000001')).rejects.toThrow('unpin it first')
    await expect(pinEntry(transport, 'f-00000001', true)).rejects.toThrow('unpin it first')
  })
})

describe('the open topics', () => {
  function storage() {
    const held = new Map<string, string>()
    return {
      held,
      getItem: (key: string) => held.get(key) ?? null,
      setItem: (key: string, value: string) => void held.set(key, value),
    }
  }

  const broken = {
    getItem: () => {
      throw new Error('no storage')
    },
    setItem: () => {
      throw new Error('no storage')
    },
  }

  it('are read back as they were written, that of no topic among them', () => {
    const s = storage()
    expect(readOpenTopics(s)).toEqual(new Set())
    writeOpenTopics(s, new Set(['', 'orchard']))
    expect(readOpenTopics(s)).toEqual(new Set(['', 'orchard']))
  })

  it('are none when what is kept cannot be read', () => {
    const s = storage()
    for (const kept of ['not JSON', '{"orchard":true}', '[1]']) {
      s.held.set('synapse-desktop.brain-topics', kept)
      expect(readOpenTopics(s)).toEqual(new Set())
    }
    expect(readOpenTopics(broken)).toEqual(new Set())
  })

  it('writes nothing and throws nothing without storage', () => {
    expect(() => writeOpenTopics(broken, new Set(['orchard']))).not.toThrow()
  })
})

describe('the tab of an entry', () => {
  const stand = (id: string, topic: string) =>
    entry(id, { type: 'experience', kind: 'stand', topic })

  it('goes by the id, and by the topic for where that stands', () => {
    expect(addressOf(entry('f-00000001'))).toBe('f-00000001')
    expect(addressOf(stand('e-00000001', 'orchard'))).toBe('stand:orchard')
  })

  it('shows what was written last of where a topic stands', () => {
    const entries = [entry('f-00000001'), stand('e-00000002', 'orchard'), stand('e-00000003', '')]
    expect(entryAt(entries, 'stand:orchard')?.id).toBe('e-00000002')
    expect(entryAt(entries, 'stand:')?.id).toBe('e-00000003')
    expect(entryAt(entries, 'f-00000001')?.id).toBe('f-00000001')
    expect(entryAt(entries, 'e-00000001')).toBeUndefined()
  })

  it('names the topic that stands somewhere', () => {
    expect(tabTitleOf(stand('e-00000001', 'orchard'))).toBe('Where orchard stands')
    expect(tabTitleOf(stand('e-00000001', ''))).toBe('Where things stand')
    expect(tabTitleOf(entry('f-00000001'))).toBe('The text of f-00000001')
  })
})
