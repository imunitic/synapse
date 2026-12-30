import { describe, expect, it } from 'vitest'
import { MAX_KEPT_TRANSCRIPT_LINES } from '../../shared/constants.ts'
import type { TerminalTranscript } from '../../shared/transport.ts'
import { ConversationPages, type PageQuery } from './transcript-pages.ts'

// A host that keeps lines `first` to `next` of one conversation, numbered as `line(n)`, and pages
// them by `size` lines.
function setup() {
  const asked: PageQuery[] = []
  const events: TerminalTranscript[] = []
  const pages = new ConversationPages(
    (_id, query) => asked.push(query),
    (event) => events.push(event),
  )
  const line = (n: number) => `line ${n}`
  const range = (from: number, to: number) =>
    Array.from({ length: to - from }, (_, i) => line(from + i))
  const answer = (from: number, to: number, first: number, next: number) =>
    pages.answer({ id: 'c', lines: range(from, to), from, first, next })
  return { pages, asked, events, range, answer }
}

describe('ConversationPages', () => {
  it('holds no more than the host keeps, and loads earlier only from there', () => {
    const { pages, asked, events, range, answer } = setup()
    const max = MAX_KEPT_TRANSCRIPT_LINES
    pages.source('c', 0, 10)
    answer(0, 10, 0, 10)
    pages.live('c', 10, range(10, max + 20))
    asked.length = 0
    events.length = 0
    pages.earlier('c')
    expect(asked).toEqual([{ before: 20 }])
  })

  it('asks for the most recent page of a conversation it has none of, and shows it', () => {
    const { pages, asked, events, range, answer } = setup()
    pages.source('c', 0, 100)
    expect(asked).toEqual([{}])
    answer(90, 100, 0, 100)
    expect(events).toEqual([
      { kind: 'page', id: 'c', lines: range(90, 100), place: 'replace', earlier: true },
    ])
  })

  it('adds live lines that follow on and leaves out those it has', () => {
    const { pages, events, range, answer } = setup()
    pages.source('c', 0, 10)
    answer(0, 10, 0, 10)
    events.length = 0
    pages.live('c', 8, range(8, 12))
    pages.live('c', 10, range(10, 12))
    expect(events).toEqual([{ kind: 'lines', id: 'c', lines: range(10, 12) }])
  })

  it('leaves live lines to the most recent page while it is awaited', () => {
    const { pages, asked, events, range } = setup()
    pages.source('c', 0, 10)
    pages.live('c', 10, range(10, 11))
    expect(events).toEqual([])
    expect(asked).toEqual([{}])
  })

  it('asks for a gap in the live lines, and for more until it has all', () => {
    const { pages, asked, events, range, answer } = setup()
    pages.source('c', 0, 10)
    answer(0, 10, 0, 10)
    events.length = 0
    pages.live('c', 15, range(15, 16))
    expect(asked.at(-1)).toEqual({ after: 10 })
    // Lines that come while it is awaited are in the pages that answer.
    pages.live('c', 16, range(16, 17))
    expect(asked).toHaveLength(2)
    answer(10, 14, 0, 17)
    expect(asked.at(-1)).toEqual({ after: 14 })
    answer(14, 17, 0, 17)
    expect(events.flatMap((e) => (e.kind === 'lines' ? e.lines : []))).toEqual(range(10, 17))
    expect(asked).toHaveLength(3)
  })

  it('after a reconnect asks only for what it missed', () => {
    const { pages, asked, events, range, answer } = setup()
    pages.source('c', 0, 10)
    answer(5, 10, 0, 10)
    events.length = 0
    pages.reconnected()
    pages.source('c', 0, 12)
    expect(asked.at(-1)).toEqual({ after: 10 })
    answer(10, 12, 0, 12)
    expect(events).toEqual([{ kind: 'lines', id: 'c', lines: range(10, 12) }])
  })

  it('starts from the most recent page when the host no longer keeps where it left off', () => {
    const { pages, asked, events, range, answer } = setup()
    pages.source('c', 0, 10)
    answer(5, 10, 0, 10)
    pages.reconnected()
    pages.source('c', 20, 30)
    expect(asked.at(-1)).toEqual({})
    answer(25, 30, 20, 30)
    expect(events.at(-1)).toEqual({
      kind: 'page',
      id: 'c',
      lines: range(25, 30),
      place: 'replace',
      earlier: true,
    })
  })

  it('forgets on a reconnect what the last connection did not answer', () => {
    const { pages, asked } = setup()
    pages.source('c', 0, 10)
    pages.reconnected()
    pages.source('c', 0, 10)
    expect(asked).toEqual([{}, {}])
  })

  it('loads the page before, once at a time, until there is none', () => {
    const { pages, asked, events, range, answer } = setup()
    pages.source('c', 0, 10)
    answer(6, 10, 0, 10)
    pages.earlier('c')
    pages.earlier('c')
    expect(asked).toEqual([{}, { before: 6 }])
    answer(2, 6, 0, 10)
    expect(events.at(-1)).toEqual({
      kind: 'page',
      id: 'c',
      lines: range(2, 6),
      place: 'before',
      earlier: true,
    })
    pages.earlier('c')
    answer(0, 2, 0, 10)
    expect(events.at(-1)).toMatchObject({ place: 'before', lines: range(0, 2), earlier: false })
    pages.earlier('c')
    expect(asked).toHaveLength(3)
  })
})
