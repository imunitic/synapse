import { describe, expect, it } from 'vitest'
import type { Action, Activity } from './activity.ts'
import {
  findMatches,
  opensActivitySearch,
  rowTexts,
  segments,
  shownActions,
} from './activity-search.ts'
import { SEARCH_LIMIT } from './search.ts'

const action = (held: Partial<Action>): Action => ({
  kind: 'command',
  title: 'Ran',
  target: null,
  detail: null,
  status: 'ok',
  ...held,
})

describe('findMatches', () => {
  const actions = [
    action({ kind: 'prompt', title: 'You', detail: 'Find the Needle' }),
    action({ title: 'Ran', target: 'grep needle .', detail: 'needle needle' }),
  ]

  it('looks in the title, the target and the result, whatever the case, oldest first', () => {
    expect(findMatches(actions, '', 'needle')).toEqual([
      { row: 0, part: 'detail', start: 9, length: 6 },
      { row: 1, part: 'target', start: 5, length: 6 },
      { row: 1, part: 'detail', start: 0, length: 6 },
      { row: 1, part: 'detail', start: 7, length: 6 },
    ])
    expect(findMatches(actions, '', 'RAN')).toEqual([
      { row: 1, part: 'title', start: 0, length: 3 },
    ])
  })

  it('finds nothing for no word, and takes signs as written', () => {
    expect(findMatches(actions, '', '')).toEqual([])
    expect(findMatches(actions, '', 'n.edle')).toEqual([])
    const signs = [action({ detail: 'a (b) [c] $d^ e*f+g? {h} i|j \\k' })]
    for (const word of ['(b)', '[c]', '$d^', 'e*f+g?', '{h}', 'i|j', '\\k']) {
      expect(findMatches(signs, '', word)).toHaveLength(1)
    }
  })

  it('looks at a path as it is shown', () => {
    const read = [action({ kind: 'read', title: 'Read', target: '/home/me/work/a.txt' })]
    expect(findMatches(read, '/home/me/work', 'work')).toEqual([])
    expect(findMatches(read, '/home/me/work', 'a.txt')).toEqual([
      { row: 0, part: 'target', start: 0, length: 5 },
    ])
  })

  it('keeps the newest matches when there are more than it counts', () => {
    const many = [action({ detail: 'x'.repeat(SEARCH_LIMIT) }), action({ detail: 'xx' })]
    const found = findMatches(many, '', 'x')
    expect(found).toHaveLength(SEARCH_LIMIT)
    expect(found.at(-1)).toMatchObject({ row: 1, start: 1 })
    expect(found[0]).toMatchObject({ row: 0, start: 2 })
  })

  it('looks no further than a result is shown', () => {
    const long = [action({ detail: `${'a'.repeat(20_000)}needle` })]
    expect(findMatches(long, '', 'needle')).toEqual([])
    expect(rowTexts(long[0]!, '').detail.endsWith('\n…')).toBe(true)
  })
})

describe('shownActions', () => {
  const activity = {
    actions: [action({ kind: 'prompt' }), action({ kind: 'command' })],
    changes: [],
  } as unknown as Activity

  it('is the kinds chosen, and all of them when none is', () => {
    expect(shownActions(activity, null, null).actions).toHaveLength(2)
    expect(shownActions(activity, new Set(), null).actions).toHaveLength(2)
    expect(shownActions(activity, new Set(['command']), null).actions).toEqual([
      activity.actions[1],
    ])
  })
})

describe('segments', () => {
  const match = (start: number) => ({ row: 0, part: 'detail' as const, start, length: 2 })

  it('cuts a text where its matches begin and end', () => {
    expect(segments('abcdef', [match(1), match(4)]).map((s) => [s.text, s.match?.start])).toEqual([
      ['a', undefined],
      ['bc', 1],
      ['d', undefined],
      ['ef', 4],
    ])
  })

  it('takes a line by where it starts, and leaves out the matches of other lines', () => {
    expect(segments('cd', [match(0), match(3), match(9)], 3).map((s) => s.text)).toEqual(['cd'])
    expect(segments('cd', [match(3)], 3)[0]?.match?.start).toBe(3)
  })
})

describe('opensActivitySearch', () => {
  const key = (held: Partial<Record<'metaKey' | 'ctrlKey' | 'shiftKey' | 'altKey', boolean>>) => ({
    key: 'f',
    metaKey: false,
    ctrlKey: false,
    shiftKey: false,
    altKey: false,
    ...held,
  })

  it('opens on Cmd+F on macOS and Ctrl+F elsewhere', () => {
    expect(opensActivitySearch(key({ metaKey: true }), 'MacIntel')).toBe(true)
    expect(opensActivitySearch(key({ ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensActivitySearch(key({ ctrlKey: true }), 'Linux x86_64')).toBe(true)
    expect(opensActivitySearch(key({ metaKey: true }), 'Win32')).toBe(false)
    expect(opensActivitySearch(key({ ctrlKey: true, shiftKey: true }), 'Win32')).toBe(false)
    expect(opensActivitySearch(key({}), 'Win32')).toBe(false)
  })
})
