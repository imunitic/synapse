import { describe, expect, it } from 'vitest'
import { MAX_KEPT_TRANSCRIPT_LINES } from '../../shared/constants.ts'
import {
  conversationsOf,
  loadEarlier,
  onConversationsChange,
  registerEarlier,
  setConversations,
  withTranscript,
  type FollowedConversation,
} from './conversations.ts'

describe('the conversations a session follows', () => {
  it('are what its terminal published last, each session apart, and go when none are left', () => {
    let told = 0
    const stop = onConversationsChange(() => (told += 1))
    const claude = { id: 'c1', harness: 'Claude' as const, cwd: '/w', lines: ['{}'] }
    setConversations('s1', [claude])
    setConversations('s2', [{ ...claude, id: 'c2' }])
    expect(conversationsOf('s1').map((c) => c.id)).toEqual(['c1'])
    expect(conversationsOf('s2').map((c) => c.id)).toEqual(['c2'])
    setConversations('s1', [])
    expect(conversationsOf('s1')).toEqual([])
    expect(conversationsOf('nobody')).toEqual([])
    stop()
    setConversations('s2', [])
    expect(told).toBe(3)
  })
})

const claude: FollowedConversation = { id: 'c', harness: 'Claude', cwd: '/p', lines: ['b'] }

describe('withTranscript', () => {
  it('holds no more live lines than the host keeps', () => {
    const many = Array.from({ length: MAX_KEPT_TRANSCRIPT_LINES }, (_, i) => `l${i}`)
    const lines = withTranscript(claude, { kind: 'lines', id: 'c', lines: many }).lines
    expect(lines).toHaveLength(MAX_KEPT_TRANSCRIPT_LINES)
    expect([lines[0], lines.at(-1)]).toEqual(['l0', `l${MAX_KEPT_TRANSCRIPT_LINES - 1}`])
  })

  it('adds live lines after those shown', () => {
    expect(withTranscript(claude, { kind: 'lines', id: 'c', lines: ['c'] }).lines).toEqual([
      'b',
      'c',
    ])
  })

  it('puts the most recent page in place of what is shown, and the page before above it', () => {
    const replaced = withTranscript(claude, {
      kind: 'page',
      id: 'c',
      lines: ['x', 'y'],
      place: 'replace',
      earlier: true,
    })
    expect(replaced).toMatchObject({ lines: ['x', 'y'], earlier: true })
    const before = withTranscript(replaced, {
      kind: 'page',
      id: 'c',
      lines: ['w'],
      place: 'before',
      earlier: false,
    })
    expect(before).toMatchObject({ lines: ['w', 'x', 'y'], earlier: false })
  })

  it('keeps the newer form of an OpenCode message that an earlier page has too', () => {
    const opencode: FollowedConversation = {
      id: 'o',
      harness: 'Opencode',
      cwd: '/p',
      lines: ['{"id":"m1","v":2}'],
    }
    const before = withTranscript(opencode, {
      kind: 'page',
      id: 'o',
      lines: ['{"id":"m0","v":1}', '{"id":"m1","v":1}'],
      place: 'before',
      earlier: false,
    })
    expect(before.lines).toEqual(['{"id":"m0","v":1}', '{"id":"m1","v":2}'])
  })
})

describe('loadEarlier', () => {
  it('asks the view registered for the session, until it goes', () => {
    const asked: string[] = []
    const stop = registerEarlier('s1', (conversation) => asked.push(conversation))
    loadEarlier('s1', 'c')
    loadEarlier('s2', 'c')
    stop()
    loadEarlier('s1', 'c')
    expect(asked).toEqual(['c'])
  })
})
