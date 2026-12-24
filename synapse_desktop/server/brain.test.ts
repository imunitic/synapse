import type { ChildProcess } from 'node:child_process'
import { EventEmitter } from 'node:events'
import { PassThrough } from 'node:stream'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { BrainMessage } from '../shared/brain.ts'
import { createBrainFollower, type BrainFollower } from './brain.ts'

const began = { began: true }

function event(id: string) {
  return {
    at: '2026-01-31T15:00:00Z',
    topic: 'garden',
    harness: 'claude',
    session: 'session-1',
    event: 'used',
    id,
    other: '',
    cue: '',
    query: '',
  }
}
const line = (id: string) => JSON.stringify(event(id)) + '\n'

// A command that does what the test tells it.
class Child extends EventEmitter {
  stdout = new PassThrough()
  killed = false
  kill() {
    this.killed = true
    this.emit('close', null)
    return true
  }
}

let children: Child[]
let sinces: string[]
let settings: string
let failing: boolean
let follower: BrainFollower

const pass = (ms = 0) => vi.advanceTimersByTimeAsync(ms)

function subscribe() {
  const seen: BrainMessage[] = []
  return { seen, leave: follower.subscribe((message) => seen.push(message)) }
}

async function print(child: Child | undefined, text: string | Buffer) {
  child?.stdout.write(text)
  await pass()
}

beforeEach(() => {
  vi.useFakeTimers({ now: new Date('2026-01-31T15:00:00.700Z') })
  children = []
  sinces = []
  settings = 'a'
  failing = false
  follower = createBrainFollower({
    start: (since) => {
      sinces.push(since)
      if (failing) return Promise.reject(new Error('no such program'))
      const child = new Child()
      children.push(child)
      return Promise.resolve(child as unknown as ChildProcess)
    },
    settings: () => Promise.resolve(settings),
    firstPauseMs: 1000,
    longestPauseMs: 4000,
    relookMs: 100_000,
  })
})

afterEach(() => {
  follower.stop()
  vi.useRealTimers()
})

describe('the follower of the brain', () => {
  it('runs one command for all subscribers, from the first to the last', async () => {
    const one = subscribe()
    await pass()
    const two = subscribe()
    await pass()
    expect(sinces).toEqual(['2026-01-31T15:00:00Z'])
    await print(children[0], line('f-00000001'))
    expect(one.seen).toEqual([began, event('f-00000001')])
    expect(two.seen).toEqual([began, event('f-00000001')])

    one.leave()
    one.leave()
    expect(children[0]?.killed).toBe(false)
    two.leave()
    expect(children[0]?.killed).toBe(true)
    await pass(200_000)
    expect(children).toHaveLength(1)

    subscribe()
    await pass()
    expect(sinces[1]).toBe('2026-01-31T15:03:20Z')
  })

  it('reads a line that comes in pieces, and drops one that is no event', async () => {
    const { seen } = subscribe()
    await pass()
    const whole = Buffer.from(line('f-ž'))
    // Between the two bytes of the letter.
    const cut = whole.indexOf('ž') + 1
    await print(children[0], whole.subarray(0, cut))
    expect(seen).toEqual([began])
    await print(children[0], whole.subarray(cut))
    await print(children[0], `{ broken\n{"event":"used"}\n\n${line('f-00000002')}`)
    expect(seen).toEqual([began, event('f-ž'), event('f-00000002')])
  })

  it('starts the command again after it ended, from the time of the end, and says so', async () => {
    const { seen } = subscribe()
    await pass(2000)
    children[0]?.emit('close', 1)
    await pass(999)
    expect(children).toHaveLength(1)
    await pass(1)
    expect(sinces).toEqual(['2026-01-31T15:00:00Z', '2026-01-31T15:00:02Z'])
    await print(children[1], line('f-00000001'))
    expect(seen).toEqual([began, began, event('f-00000001')])
  })

  it('waits longer after each end, and as at first after the command ran for long', async () => {
    subscribe()
    await pass()
    for (const [at, pause] of [1000, 2000, 4000, 4000].entries()) {
      children[at]?.emit('close', 1)
      await pass(pause - 1)
      expect(children).toHaveLength(at + 1)
      await pass(1)
      expect(children).toHaveLength(at + 2)
    }
    await pass(4001)
    children[4]?.emit('close', 1)
    await pass(1000)
    expect(children).toHaveLength(6)
  })

  it('tries again when the command cannot be started, and loses nothing of that time', async () => {
    failing = true
    const { seen } = subscribe()
    await pass(1000)
    expect(seen).toEqual([began])
    failing = false
    await pass(2000)
    expect(children).toHaveLength(1)
    expect(new Set(sinces)).toEqual(new Set(['2026-01-31T15:00:00Z']))
    expect(seen).toEqual([began, began])
  })

  it('starts the command again when the settings change, and only then', async () => {
    const { seen } = subscribe()
    await pass(100_000)
    expect(children).toHaveLength(1)
    settings = 'b'
    await pass(100_000)
    expect(children.map((child) => child.killed)).toEqual([true, false])
    expect(sinces[1]).toBe('2026-01-31T15:03:20Z')
    expect(seen).toEqual([began, began])
    await pass(100_000)
    expect(children).toHaveLength(2)
  })

  it('starts nothing after it was stopped', async () => {
    subscribe()
    await pass()
    follower.stop()
    expect(children[0]?.killed).toBe(true)
    const { seen } = subscribe()
    settings = 'b'
    await pass(200_000)
    expect(children).toHaveLength(1)
    expect(seen).toEqual([])
  })

  it('ends a command that was still starting when it was stopped', async () => {
    let started: (child: ChildProcess) => void = () => undefined
    follower = createBrainFollower({
      start: () => new Promise((resolve) => (started = resolve)),
      settings: () => Promise.resolve(settings),
    })
    subscribe()
    await pass()
    follower.stop()
    const child = new Child()
    started(child as unknown as ChildProcess)
    await pass()
    expect(child.killed).toBe(true)
  })
})
